// App/Sources/kaelShotApp.swift
import SwiftUI

@main
enum KaelShotMain {
    @MainActor
    static func main() {
        // Finish helper requests before SwiftUI/AppKit starts an application
        // lifecycle. An OCR retry must not take focus from the running app.
        if OCRProcessFallback.runHelperIfRequested() {
            return
        }
        KaelShotApp.main()
    }
}

struct KaelShotApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate

    var body: some Scene {
        Settings {
            EmptyView()
        }
        .commands {
            CommandGroup(replacing: .appSettings) {
                Button(String(localized: "Settings…")) {
                    appDelegate.showPreferences()
                }
                .keyboardShortcut(",", modifiers: .command)
            }
        }
    }
}
