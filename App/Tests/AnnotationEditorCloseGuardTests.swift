import XCTest
@testable import kaelShot

@MainActor
final class AnnotationEditorCloseGuardTests: XCTestCase {
    func testCleanDocumentClosesWithoutPrompt() {
        var confirmCount = 0
        let shouldClose = AnnotationEditorCloseGuard.shouldClose(
            hasUnsavedChanges: false,
            confirmDiscard: {
                confirmCount += 1
                return true
            }
        )
        XCTAssertTrue(shouldClose)
        XCTAssertEqual(confirmCount, 0)
    }

    func testDirtyDocumentClosesWhenConfirmed() {
        var confirmCount = 0
        let shouldClose = AnnotationEditorCloseGuard.shouldClose(
            hasUnsavedChanges: true,
            confirmDiscard: {
                confirmCount += 1
                return true
            }
        )
        XCTAssertTrue(shouldClose)
        XCTAssertEqual(confirmCount, 1)
    }

    func testDirtyDocumentStaysOpenWhenDeclined() {
        let shouldClose = AnnotationEditorCloseGuard.shouldClose(
            hasUnsavedChanges: true,
            confirmDiscard: { false }
        )
        XCTAssertFalse(shouldClose)
    }

    func testSystemAlertSupportsRepeatedAreaCapturesWithoutBecomingModalAgain() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
            NotificationCenter.default.post(name: .kaelShotCaptureDidFreezeDesktop, object: nil)
        }

        let shouldClose = AnnotationEditorCloseGuard.presentDiscardAlert(above: nil)

        XCTAssertFalse(shouldClose)
        XCTAssertNil(NSApp.modalWindow)
        XCTAssertTrue(AnnotationEditorCloseGuard.isSuspendedAlertVisibleForTesting)

        NotificationCenter.default.post(name: .kaelShotCaptureDidEnd, object: nil)
        XCTAssertNil(NSApp.modalWindow)
        XCTAssertTrue(AnnotationEditorCloseGuard.isModelessAlertVisibleForTesting)

        // A second close request must reuse the restored modeless alert rather
        // than presenting a second modal discard dialog on top of it.
        XCTAssertFalse(AnnotationEditorCloseGuard.presentDiscardAlert(above: nil))
        XCTAssertNil(NSApp.modalWindow)
        XCTAssertTrue(AnnotationEditorCloseGuard.isModelessAlertVisibleForTesting)

        NotificationCenter.default.post(name: .kaelShotCaptureDidFreezeDesktop, object: nil)
        XCTAssertNil(NSApp.modalWindow)
        XCTAssertTrue(AnnotationEditorCloseGuard.isSuspendedAlertVisibleForTesting)

        NotificationCenter.default.post(name: .kaelShotCaptureDidEnd, object: nil)
        XCTAssertNil(NSApp.modalWindow)
        XCTAssertTrue(AnnotationEditorCloseGuard.isModelessAlertVisibleForTesting)

        AnnotationEditorCloseGuard.dismissSuspendedAlertForTesting()
        XCTAssertNil(NSApp.modalWindow)
    }
}
