// Packages/AIKit/Sources/AIKit/OpenAICompatibleClient.swift
import CoreGraphics
import Foundation
import ImageIO
import SharedKit
import UniformTypeIdentifiers

/// OpenAI-compatible Vision Chat Completions client supporting Server-Sent Events (SSE) streaming,
/// multi-turn follow-up questions, and both cloud APIs and local Ollama/LM Studio endpoints.
public enum OpenAICompatibleClient {
    private static let defaultSystemPrompt =
        "You are Kael Shot AI Assistant, a concise, accurate visual desktop assistant. Answer clearly using clean Markdown and match the user's language."

    /// Encodes a screenshot into a base64 JPEG data URL, downscaling overly large
    /// Retina captures to at most 1600px on the long edge to keep latency and token cost low.
    public static func encodeImageDataURL(_ image: CGImage, maxLongEdge: Int = 1600, quality: CGFloat = 0.82) -> String? {
        let prepared: CGImage
        let longEdge = max(image.width, image.height)
        if longEdge > maxLongEdge {
            let scale = Double(maxLongEdge) / Double(longEdge)
            let newW = max(1, Int((Double(image.width) * scale).rounded()))
            let newH = max(1, Int((Double(image.height) * scale).rounded()))
            prepared = ImageUtilities.scaled(image, maxWidth: newW, maxHeight: newH) ?? image
        } else {
            prepared = image
        }

        let mutableData = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(
            mutableData,
            UTType.jpeg.identifier as CFString,
            1,
            nil
        ) else {
            return nil
        }
        let options: [CFString: Any] = [
            kCGImageDestinationLossyCompressionQuality: quality,
        ]
        CGImageDestinationAddImage(dest, prepared, options as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { return nil }
        let base64 = (mutableData as Data).base64EncodedString()
        return "data:image/jpeg;base64,\(base64)"
    }

    /// Builds an OpenAI-compatible `/chat/completions` JSON request body.
    public static func buildRequestBody(
        configuration: AIConfiguration,
        imageDataURL: String?,
        messages: [AIMessage],
        stream: Bool
    ) throws -> Data {
        var apiMessages: [[String: Any]] = [
            [
                "role": "system",
                "content": defaultSystemPrompt,
            ],
        ]

        var attachedImage = false
        for message in messages {
            if message.role == .user, !attachedImage, let imageDataURL {
                attachedImage = true
                apiMessages.append([
                    "role": "user",
                    "content": [
                        [
                            "type": "text",
                            "text": message.text,
                        ],
                        [
                            "type": "image_url",
                            "image_url": [
                                "url": imageDataURL,
                                "detail": "auto",
                            ],
                        ],
                    ],
                ])
            } else {
                apiMessages.append([
                    "role": message.role.rawValue,
                    "content": message.text,
                ])
            }
        }

        let payload: [String: Any] = [
            "model": configuration.model,
            "messages": apiMessages,
            "temperature": configuration.temperature,
            "stream": stream,
        ]
        return try JSONSerialization.data(withJSONObject: payload)
    }

    /// Parses one SSE `data: ...` line and returns the incremental delta text if present.
    public static func parseSSEDelta(line: String) -> String? {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("data:") else { return nil }
        let payload = trimmed.dropFirst(5).trimmingCharacters(in: .whitespaces)
        if payload == "[DONE]" || payload.isEmpty { return nil }
        guard let data = payload.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choices = json["choices"] as? [[String: Any]],
              let first = choices.first else {
            return nil
        }
        if let delta = first["delta"] as? [String: Any],
           let content = delta["content"] as? String {
            return content
        }
        if let message = first["message"] as? [String: Any],
           let content = message["content"] as? String {
            return content
        }
        return nil
    }

    /// Streams an assistant reply for `messages` (attaching `image` to the first user message).
    public static func streamChat(
        configuration: AIConfiguration,
        image: CGImage?,
        messages: [AIMessage],
        session: URLSession = .shared
    ) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    guard let url = configuration.chatCompletionsURL else {
                        throw AIError.invalidEndpoint(configuration.baseURL)
                    }
                    if !configuration.isLocalEndpoint && configuration.apiKey.isEmpty {
                        throw AIError.missingAPIKey
                    }

                    let dataURL: String?
                    if let image {
                        guard let encoded = encodeImageDataURL(image) else {
                            throw AIError.imageEncodingFailed
                        }
                        dataURL = encoded
                    } else {
                        dataURL = nil
                    }

                    var request = URLRequest(url: url, timeoutInterval: 90)
                    request.httpMethod = "POST"
                    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
                    request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
                    if !configuration.apiKey.isEmpty {
                        request.setValue("Bearer \(configuration.apiKey)", forHTTPHeaderField: "Authorization")
                    }
                    request.httpBody = try buildRequestBody(
                        configuration: configuration,
                        imageDataURL: dataURL,
                        messages: messages,
                        stream: true
                    )

                    let (bytes, response) = try await session.bytes(for: request)
                    guard let http = response as? HTTPURLResponse else {
                        throw AIError.invalidResponse
                    }

                    if !(200..<300).contains(http.statusCode) {
                        var errorBody = ""
                        for try await line in bytes.lines {
                            errorBody += line
                            if errorBody.count > 600 { break }
                        }
                        let message = extractServerErrorMessage(from: errorBody)
                        throw AIError.httpError(statusCode: http.statusCode, message: message)
                    }

                    var emittedAny = false
                    var fallbackBuffer = ""

                    for try await line in bytes.lines {
                        if Task.isCancelled { break }
                        if let chunk = parseSSEDelta(line: line), !chunk.isEmpty {
                            emittedAny = true
                            continuation.yield(chunk)
                        } else if !emittedAny {
                            fallbackBuffer += line
                        }
                    }

                    // Fallback for proxies that ignore `stream: true` and return a single JSON response.
                    if !emittedAny, !fallbackBuffer.isEmpty,
                       let data = fallbackBuffer.data(using: .utf8),
                       let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                       let choices = json["choices"] as? [[String: Any]],
                       let first = choices.first,
                       let msg = first["message"] as? [String: Any],
                       let content = msg["content"] as? String,
                       !content.isEmpty {
                        continuation.yield(content)
                    }

                    continuation.finish()
                } catch let err as AIError {
                    continuation.finish(throwing: err)
                } catch is CancellationError {
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: AIError.network(error.localizedDescription))
                }
            }

            continuation.onTermination = { _ in
                task.cancel()
            }
        }
    }

    /// Runs a lightweight non-streaming text-only completion to verify credentials and model access.
    public static func testConnection(
        configuration: AIConfiguration,
        session: URLSession = .shared
    ) async throws -> String {
        guard let url = configuration.chatCompletionsURL else {
            throw AIError.invalidEndpoint(configuration.baseURL)
        }
        if !configuration.isLocalEndpoint && configuration.apiKey.isEmpty {
            throw AIError.missingAPIKey
        }

        var request = URLRequest(url: url, timeoutInterval: 20)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if !configuration.apiKey.isEmpty {
            request.setValue("Bearer \(configuration.apiKey)", forHTTPHeaderField: "Authorization")
        }
        let body: [String: Any] = [
            "model": configuration.model,
            "messages": [
                ["role": "user", "content": "Reply with OK only."],
            ],
            "max_tokens": 8,
            "stream": false,
        ]
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw AIError.invalidResponse
        }
        guard (200..<300).contains(http.statusCode) else {
            let text = String(data: data, encoding: .utf8) ?? ""
            throw AIError.httpError(statusCode: http.statusCode, message: extractServerErrorMessage(from: text))
        }
        if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let choices = json["choices"] as? [[String: Any]],
           let first = choices.first,
           let msg = first["message"] as? [String: Any],
           let content = msg["content"] as? String {
            return content.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return "OK"
    }

    private static func extractServerErrorMessage(from raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let data = trimmed.data(using: .utf8),
           let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            if let err = json["error"] as? [String: Any], let msg = err["message"] as? String {
                return msg
            }
            if let msg = json["message"] as? String {
                return msg
            }
        }
        return trimmed.isEmpty ? "Unknown server error" : String(trimmed.prefix(180))
    }
}
