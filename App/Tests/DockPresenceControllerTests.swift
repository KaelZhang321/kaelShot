import AppKit
import SharedKit
import XCTest
@testable import kaelShot

@MainActor
final class DockPresenceControllerTests: XCTestCase {
    private func makeWindow(tagged: Bool = true) -> NSWindow {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 200, height: 100),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        if tagged {
            window.identifier = DockPresenceController.windowIdentifier
        }
        return window
    }

    func testVisibleTaggedWindowShowsInDock() {
        let window = makeWindow()
        window.orderFront(nil)
        defer { window.orderOut(nil) }
        XCTAssertTrue(DockPresenceController.shouldShowInDock(windows: [window]))
    }

    func testOrderedOutTaggedWindowDoesNotCount() {
        let window = makeWindow()
        window.orderFront(nil)
        window.orderOut(nil)
        XCTAssertFalse(DockPresenceController.shouldShowInDock(windows: [window]))
    }

    func testHidingTheAppKeepsTheDockTile() {
        let window = makeWindow()
        XCTAssertFalse(window.isVisible)
        XCTAssertEqual(
            DockPresenceController.policy(windows: [window], appIsHidden: true, current: .regular),
            .regular
        )
        XCTAssertEqual(
            DockPresenceController.policy(windows: [window], appIsHidden: false, current: .regular),
            .accessory
        )
    }

    func testOtherAppFullScreenSpaceKeepsMenusVisible() {
        let window = makeWindow()
        window.orderFront(nil)
        defer { window.orderOut(nil) }
        let policy = { (space: DockPresenceController.ActiveSpace, current: NSApplication.ActivationPolicy) in
            DockPresenceController.policy(windows: [window], appIsHidden: false, current: current, activeSpace: space)
        }
        XCTAssertEqual(policy(.normal, .accessory), .regular)
        XCTAssertEqual(policy(.otherAppFullScreen, .regular), .accessory)
        XCTAssertEqual(policy(.elsewhere, .accessory), .accessory)
        XCTAssertEqual(policy(.elsewhere, .regular), .regular)
    }

    func testUntaggedTitledWindowsDoNotCount() {
        let window = makeWindow(tagged: false)
        window.orderFront(nil)
        let colorPanel = NSColorPanel.shared
        colorPanel.orderFront(nil)
        defer {
            window.orderOut(nil)
            colorPanel.orderOut(nil)
        }
        XCTAssertFalse(DockPresenceController.shouldShowInDock(windows: [window, colorPanel]))
    }

    func testAlwaysShowInDockKeepsRegularPolicyWithoutWindows() {
        XCTAssertEqual(
            DockPresenceController.policy(
                windows: [],
                appIsHidden: false,
                current: .accessory,
                activeSpace: .normal,
                alwaysShowInDock: true
            ),
            .regular
        )
    }

    func testMenuBarControllerCreatesVisibleStatusIconWithMenuAndDockMenu() throws {
        let suiteName = "MenuBarControllerTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { UserDefaults.standard.removePersistentDomain(forName: suiteName) }
        let settings = AppSettings(defaults: defaults)
        let controller = MenuBarController(
            settings: settings,
            captureCoordinator: CaptureCoordinator(settings: settings),
            recordingCoordinator: RecordingCoordinator(settings: settings),
            ocrCoordinator: OCRCoordinator(settings: settings),
            translationCoordinator: TranslationCoordinator(settings: settings),
            historyCoordinator: HistoryCoordinator(settings: settings),
            colorPickerCoordinator: ColorPickerCoordinator(settings: settings),
            desktopIconsCover: DesktopIconsCover(),
            onShowPreferences: {}
        )
        defer {
            settings.showMenuBarIcon = false
            NotificationCenter.default.post(name: .menuBarVisibilityChanged, object: nil)
        }

        let item = try XCTUnwrap(controller.activeStatusItem)
        XCTAssertTrue(item.isVisible)
        XCTAssertEqual(item.autosaveName, MenuBarController.statusItemAutosaveName)
        XCTAssertNotNil(item.button?.image)
        XCTAssertTrue(item.button?.image?.isTemplate == true)
        XCTAssertGreaterThan(item.menu?.items.count ?? 0, 10)

        let dockMenu = controller.buildDockMenu()
        XCTAssertGreaterThan(dockMenu.items.count, 10)
        XCTAssertFalse(dockMenu.items.contains { $0.title.contains("Quit") })
    }
}

@MainActor
final class DockPresenceControllerIntegrationTests: XCTestCase {
    private func drainMainQueue() {
        let deadline = Date().addingTimeInterval(0.3)
        while Date() < deadline {
            RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.02))
        }
    }

    func testPolicyFollowsEditorLifecycle() throws {
        let originalPolicy = NSApp.activationPolicy()
        defer {
            NSApp.setActivationPolicy(originalPolicy)
            NSApp.activate(ignoringOtherApps: true)
        }
        NSApp.setActivationPolicy(.accessory)
        let controller = DockPresenceController()
        _ = controller

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 200, height: 100),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.identifier = DockPresenceController.windowIdentifier

        window.makeKeyAndOrderFront(nil)
        drainMainQueue()
        try XCTSkipIf(
            DockPresenceController.activeSpace(of: [window]) == .otherAppFullScreen,
            "Run from a desktop Space; another app's full-screen Space keeps kaelShot out of the Dock"
        )
        XCTAssertEqual(NSApp.activationPolicy(), .regular)

        window.close()
        drainMainQueue()
        XCTAssertEqual(NSApp.activationPolicy(), .accessory)
    }

    func testDockIconVisibilityToggleAppliesImmediately() {
        let originalPolicy = NSApp.activationPolicy()
        defer {
            NSApp.setActivationPolicy(originalPolicy)
            NSApp.activate(ignoringOtherApps: true)
        }
        NSApp.setActivationPolicy(.accessory)
        var showInDock = false
        let controller = DockPresenceController(alwaysShowInDock: { showInDock })
        _ = controller

        showInDock = true
        NotificationCenter.default.post(name: .dockIconVisibilityChanged, object: nil)
        XCTAssertEqual(NSApp.activationPolicy(), .regular)

        showInDock = false
        NotificationCenter.default.post(name: .dockIconVisibilityChanged, object: nil)
        XCTAssertEqual(NSApp.activationPolicy(), .accessory)
    }
}
