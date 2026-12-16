import Foundation
import Testing
@testable import SharedKit

@Suite("Automation URL actions")
struct AutomationURLActionTests {
    @Test("Supported URLs map to capture actions")
    func supportedURLs() {
        let cases: [(String, AutomationURLAction)] = [
            ("kaelshot://grab/area", .captureArea),
            ("kaelshot://grab/fullscreen", .captureFullscreen),
            ("kaelshot://grab/window", .captureWindow),
            ("kaelshot://grab/window-under-cursor", .captureWindowUnderCursor),
            ("kaelshot://grab/all-in-one", .captureAllInOne),
            ("kaelshot://grab/scrolling", .captureScrolling),
            ("kaelshot://grab/self-timer", .captureSelfTimer),
            ("kaelshot://grab/last-area", .captureLastArea),
            ("kaelshot://grab/clipboard", .captureAreaToClipboard),
            ("kaelshot://grab/area-to-clipboard", .captureAreaToClipboard),
            ("kaelshot://grab/share", .captureAreaAndShare),
            ("kaelshot://grab/area-and-share", .captureAreaAndShare),
            ("kaelshot://grab/annotate", .captureAreaAndAnnotate),
            ("kaelshot://grab/area-and-annotate", .captureAreaAndAnnotate),
            ("kaelshot://grab/area-and-pin", .captureAreaAndPin),
            ("kaelshot://grab/pin", .pinFromClipboard),
            ("kaelshot://grab/pin-from-clipboard", .pinFromClipboard),
            ("kaelshot://grab/edit-clipboard", .editClipboardImage),
            ("kaelshot://grab/edit-clipboard-image", .editClipboardImage),
            ("kaelshot://grab/open-image", .openImageFile),
            ("kaelshot://grab/open-image-file", .openImageFile),
            ("kaelshot://grab/ocr", .captureOCR),
            ("kaelshot://grab/text", .captureOCR),
            ("kaelshot://grab/capture-text", .captureOCR),
            ("kaelshot://grab/translate", .captureAndTranslate),
            ("kaelshot://grab/capture-and-translate", .captureAndTranslate),
            ("kaelshot://grab/translate-selection", .translateSelectedText),
            ("kaelshot://grab/translate-selected-text", .translateSelectedText),
            ("kaelshot://grab/translate-text", .translateTypedText),
            ("kaelshot://grab/translate-typed-text", .translateTypedText),
            ("kaelshot://grab/color-picker", .pickScreenColor),
            ("kaelshot://grab/pick-color", .pickScreenColor),
            ("kaelshot://grab/record", .recordArea),
            ("kaelshot://grab/record-area", .recordArea),
            ("kaelshot://grab/record-screen", .recordArea),
            ("kaelshot://grab/record-fullscreen", .recordFullscreen),
            ("kaelshot://grab/record-full-screen", .recordFullscreen),
            ("kaelshot://grab/hide-desktop-icons", .hideDesktopIcons),
            ("kaelshot://grab/show-desktop-icons", .showDesktopIcons),
            ("kaelshot://grab/toggle-desktop-icons", .toggleDesktopIcons),
            ("kaelshot://grab/history", .openHistory),
            ("kaelshot://grab/screenshot-history", .openHistory),
            ("kaelshot://grab/preferences", .openPreferences),
            ("kaelshot://grab/settings", .openPreferences),
            ("KAELSHOT://GRAB/area", .captureArea),
            ("KAELSHOT://GRAB/ocr", .captureOCR),
            ("KAELSHOT://GRAB/record", .recordArea),
        ]

        for (rawURL, expected) in cases {
            #expect(AutomationURLAction(url: URL(string: rawURL)!) == expected)
        }
    }

    @Test("Unsupported or parameterized URLs are rejected")
    func unsupportedURLs() {
        let urls = [
            "https://grab/area",
            "kaelshot://capture/area",
            "kaelshot://grab",
            "kaelshot://grab/AREA",
            "kaelshot://grab/RECORD",
            "kaelshot://grab/unknown",
            "kaelshot://grab/nonexistent",
            "kaelshot://grab//area",
            "kaelshot://grab/area/",
            "kaelshot://grab/%61rea",
            "kaelshot://grab/area/extra",
            "kaelshot://grab/area?then=save",
            "kaelshot://grab/area#fragment",
            "kaelshot://user@grab/area",
            "kaelshot://grab:123/area",
        ]

        for rawURL in urls {
            #expect(AutomationURLAction(url: URL(string: rawURL)!) == nil)
        }
    }

    @Test("Request buffer retains only the first action until ready")
    func retainsFirstAction() {
        var buffer = AutomationURLRequestBuffer()
        buffer.enqueue(.captureArea)
        buffer.enqueue(.captureWindow)

        #expect(buffer.takeIfReady(
            coordinatorIsReady: false,
            captureSelectionIsActive: false
        ) == nil)
        #expect(buffer.takeIfReady(
            coordinatorIsReady: true,
            captureSelectionIsActive: false
        ) == .captureArea)
        #expect(buffer.takeIfReady(
            coordinatorIsReady: true,
            captureSelectionIsActive: false
        ) == nil)
    }

    @Test("Busy selection consumes and discards the pending action")
    func busySelectionDropsAction() {
        var buffer = AutomationURLRequestBuffer()
        buffer.enqueue(.captureFullscreen)

        #expect(buffer.takeIfReady(
            coordinatorIsReady: true,
            captureSelectionIsActive: true
        ) == nil)
        #expect(buffer.takeIfReady(
            coordinatorIsReady: true,
            captureSelectionIsActive: false
        ) == nil)
    }
}
