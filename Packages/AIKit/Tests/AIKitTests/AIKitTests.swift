// Packages/AIKit/Tests/AIKitTests/AIKitTests.swift
import Foundation
import Testing
@testable import AIKit

@Suite("AIKit")
struct AIKitTests {
    @Test("Normalizes chat completions URL with or without trailing slash")
    func normalizesEndpointURL() {
        let a = AIConfiguration(baseURL: "https://api.openai.com/v1/", model: "gpt-4o-mini", apiKey: "sk-test")
        #expect(a.chatCompletionsURL?.absoluteString == "https://api.openai.com/v1/chat/completions")

        let b = AIConfiguration(baseURL: "http://127.0.0.1:11434/v1/chat/completions", model: "llama3.2-vision", apiKey: "")
        #expect(b.chatCompletionsURL?.absoluteString == "http://127.0.0.1:11434/v1/chat/completions")
        #expect(b.isLocalEndpoint == true)
        #expect(a.isLocalEndpoint == false)
    }

    @Test("Parses OpenAI SSE delta chunks and ignores [DONE]")
    func parsesSSEChunks() {
        let line = #"data: {"id":"1","choices":[{"delta":{"content":"Hello "}}]}"#
        #expect(OpenAICompatibleClient.parseSSEDelta(line: line) == "Hello ")
        #expect(OpenAICompatibleClient.parseSSEDelta(line: "data: [DONE]") == nil)
        #expect(OpenAICompatibleClient.parseSSEDelta(line: ": keepalive") == nil)
    }

    @Test("Builds multimodal request body attaching image to first user turn")
    func buildsMultimodalBody() throws {
        let config = AIConfiguration(baseURL: "https://api.openai.com/v1", model: "gpt-4o-mini", apiKey: "sk-test")
        let messages = [
            AIMessage(role: .user, text: "Summarize this"),
            AIMessage(role: .assistant, text: "Done"),
            AIMessage(role: .user, text: "Translate to English"),
        ]
        let body = try OpenAICompatibleClient.buildRequestBody(
            configuration: config,
            imageDataURL: "data:image/jpeg;base64,AAA",
            messages: messages,
            stream: true
        )
        let json = try #require(JSONSerialization.jsonObject(with: body) as? [String: Any])
        #expect(json["model"] as? String == "gpt-4o-mini")
        #expect(json["stream"] as? Bool == true)
        let apiMsgs = try #require(json["messages"] as? [[String: Any]])
        #expect(apiMsgs.count == 4) // system + 3 turns
        #expect(apiMsgs[1]["content"] is [[String: Any]])
        #expect(apiMsgs[3]["content"] as? String == "Translate to English")
    }
}
