import DeskDaemonCore
import XCTest

final class BindingAndActionTests: XCTestCase {
    func testBindingValidatorRejectsDuplicateEnabledGestures() {
        let validator = BindingValidator()
        let first = ActionBinding(gestureKind: .pinch, isEnabled: true, action: .runNoOp)
        let second = ActionBinding(gestureKind: .pinch, isEnabled: true, action: .runNoOp)

        XCTAssertThrowsError(try validator.validate([first, second]))
    }

    func testBindingLookupIgnoresDisabledBindings() {
        let validator = BindingValidator()
        let event = GestureEvent(timestamp: Date(), kind: .pinch, confidence: 0.9)
        let binding = ActionBinding(gestureKind: .pinch, isEnabled: false, action: .runNoOp)

        XCTAssertNil(validator.binding(for: event, in: [binding]))
    }

    func testNoOpActionExecutesWithoutAccessibility() {
        let executor = ActionExecutor(trustChecker: StaticTrustChecker(isTrustedValue: false))
        let event = GestureEvent(timestamp: Date(), kind: .pinch, confidence: 0.9)
        let binding = ActionBinding(gestureKind: .pinch, isEnabled: true, action: .runNoOp)

        let result = executor.executeSync(event: event, binding: binding, now: Date())

        XCTAssertEqual(result.status, .executed)
    }

    func testKeyboardActionDeniedWithoutAccessibility() {
        let executor = ActionExecutor(trustChecker: StaticTrustChecker(isTrustedValue: false))
        let event = GestureEvent(timestamp: Date(), kind: .pinch, confidence: 0.9)
        let binding = ActionBinding(
            gestureKind: .pinch,
            isEnabled: true,
            action: .keyboardShortcut(KeyboardShortcutDefinition(key: .a, modifiers: [.command]))
        )

        let result = executor.executeSync(event: event, binding: binding, now: Date())

        XCTAssertEqual(result.status, .denied("Accessibility permission missing"))
    }

    func testMediaActionDeniedWithoutAccessibility() {
        let executor = ActionExecutor(trustChecker: StaticTrustChecker(isTrustedValue: false))
        let event = GestureEvent(timestamp: Date(), kind: .pinch, confidence: 0.9)
        let binding = ActionBinding(gestureKind: .pinch, isEnabled: true, action: .mediaKey(.volumeUp))

        let result = executor.executeSync(event: event, binding: binding, now: Date())

        XCTAssertEqual(result.status, .denied("Accessibility permission missing"))
    }

    func testRepeatedMediaActionDeniedWithoutAccessibility() {
        let executor = ActionExecutor(trustChecker: StaticTrustChecker(isTrustedValue: false))
        let event = GestureEvent(timestamp: Date(), kind: .pinch, confidence: 0.9)
        let binding = ActionBinding(gestureKind: .pinch, isEnabled: true, action: .mediaKeyPress(.volumeDown, count: 5))

        let result = executor.executeSync(event: event, binding: binding, now: Date())

        XCTAssertEqual(result.status, .denied("Accessibility permission missing"))
    }

    func testShortcutBackedSystemActionDeniedWithoutAccessibility() {
        let executor = ActionExecutor(trustChecker: StaticTrustChecker(isTrustedValue: false))
        let event = GestureEvent(timestamp: Date(), kind: .pinch, confidence: 0.9)
        let binding = ActionBinding(gestureKind: .pinch, isEnabled: true, action: .systemAction(.appWindows))

        let result = executor.executeSync(event: event, binding: binding, now: Date())

        XCTAssertEqual(result.status, .denied("Accessibility permission missing"))
    }

    func testWindowSnapSystemActionDeniedWithoutAccessibility() {
        let executor = ActionExecutor(trustChecker: StaticTrustChecker(isTrustedValue: false))
        let event = GestureEvent(timestamp: Date(), kind: .pinch, confidence: 0.9)
        let binding = ActionBinding(gestureKind: .pinch, isEnabled: true, action: .systemAction(.windowLeftHalf))

        let result = executor.executeSync(event: event, binding: binding, now: Date())

        XCTAssertEqual(result.status, .denied("Accessibility permission missing"))
    }

    func testKeyCodeMappingIncludesExpectedKeys() {
        XCTAssertEqual(KeyCodeMapper.keyCode(for: .a), 0)
        XCTAssertEqual(KeyCodeMapper.keyCode(for: .leftArrow), 123)
        XCTAssertTrue(KeyCodeMapper.flags(for: [.command]).contains(.maskCommand))
        XCTAssertEqual(MediaKeyCodeMapper.keyCode(for: .volumeUp), 0)
        XCTAssertEqual(MediaKeyCodeMapper.keyCode(for: .playPause), 16)
    }

    func testKnownApplicationPathFallbacks() {
        XCTAssertEqual(KnownApplicationPaths.path(for: "com.apple.finder"), "/System/Library/CoreServices/Finder.app")
        XCTAssertEqual(KnownApplicationPaths.path(for: "com.apple.exposelauncher"), "/System/Applications/Mission Control.app")
        XCTAssertEqual(KnownApplicationPaths.path(for: "com.apple.systempreferences"), "/System/Applications/System Settings.app")
    }

    private struct StaticTrustChecker: AccessibilityTrustChecking {
        let isTrustedValue: Bool

        func isTrusted() -> Bool {
            isTrustedValue
        }
    }
}
