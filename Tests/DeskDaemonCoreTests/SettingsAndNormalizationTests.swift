import DeskDaemonCore
import XCTest

@MainActor
final class SettingsAndNormalizationTests: XCTestCase {
    func testSettingsPersistAndReload() throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
            .appendingPathExtension("json")
        defer { try? FileManager.default.removeItem(at: url) }

        let store = BindingStore(fileURL: url)
        var settings = store.settings
        settings.captureEnabledOnLaunch = true

        try store.replace(settings)

        let reloaded = BindingStore(fileURL: url)
        XCTAssertTrue(reloaded.settings.captureEnabledOnLaunch)
        XCTAssertEqual(reloaded.settings.schemaVersion, 4)
        XCTAssertEqual(reloaded.settings.gestureThresholds.minimumLandmarkConfidence, 0.45)
        XCTAssertEqual(reloaded.settings.gestureThresholds.minimumGestureConfidence, 0.85)
        XCTAssertEqual(reloaded.settings.gestureThresholds.requiredStableFrames, 4)
        XCTAssertEqual(reloaded.settings.gestureThresholds.swipeVelocity, 0.58)
    }

    func testReloadAddsMissingGestureBindings() throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
            .appendingPathExtension("json")
        defer { try? FileManager.default.removeItem(at: url) }

        let oldSettings = DeskDaemonSettings(schemaVersion: 1, gestureThresholds: GestureThresholds(
            minimumLandmarkConfidence: 0.65,
            minimumGestureConfidence: 0.75,
            requiredStableFrames: 1
        ), bindings: [
            ActionBinding(gestureKind: .pinch, isEnabled: false, action: .runNoOp)
        ])
        let encoder = JSONEncoder()
        let data = try encoder.encode(oldSettings)
        try data.write(to: url)

        let reloaded = BindingStore(fileURL: url)
        let kinds = Set(reloaded.settings.bindings.map(\.gestureKind))

        XCTAssertEqual(kinds, Set(GestureKind.allCases))
        XCTAssertEqual(reloaded.settings.schemaVersion, 4)
        XCTAssertEqual(reloaded.settings.gestureThresholds.minimumLandmarkConfidence, 0.45)
        XCTAssertEqual(reloaded.settings.gestureThresholds.minimumGestureConfidence, 0.85)
        XCTAssertEqual(reloaded.settings.gestureThresholds.requiredStableFrames, 4)
        XCTAssertEqual(reloaded.settings.gestureThresholds.swipeVelocity, 0.58)
    }

    func testReloadMigratesStrictSwipeVelocity() throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
            .appendingPathExtension("json")
        defer { try? FileManager.default.removeItem(at: url) }

        let oldSettings = DeskDaemonSettings(schemaVersion: 2, gestureThresholds: GestureThresholds(swipeVelocity: 1.2))
        try JSONEncoder().encode(oldSettings).write(to: url)

        let reloaded = BindingStore(fileURL: url)

        XCTAssertEqual(reloaded.settings.schemaVersion, 4)
        XCTAssertEqual(reloaded.settings.gestureThresholds.swipeVelocity, 0.58)
    }

    func testReloadMigratesLegacyPresetActionsToSystemActions() throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
            .appendingPathExtension("json")
        defer { try? FileManager.default.removeItem(at: url) }

        let oldSettings = DeskDaemonSettings(schemaVersion: 2, bindings: [
            ActionBinding(
                gestureKind: .pinch,
                isEnabled: true,
                action: .keyboardShortcut(KeyboardShortcutDefinition(key: .upArrow, modifiers: [.control]))
            ),
            ActionBinding(
                gestureKind: .peaceSign,
                isEnabled: true,
                action: .openApplication(bundleIdentifier: "com.apple.finder")
            )
        ])
        let data = try JSONEncoder().encode(oldSettings)
        try data.write(to: url)

        let reloaded = BindingStore(fileURL: url)
        let actions = reloaded.settings.bindings.map(\.action)

        XCTAssertTrue(actions.contains(.systemAction(.missionControl)))
        XCTAssertTrue(actions.contains(.systemAction(.showFinder)))
    }

    func testHandPoseNormalizationClampsCoordinates() {
        let point = HandPoseService.normalizedPoint(
            name: .wrist,
            location: CGPoint(x: 1.2, y: -0.1),
            confidence: 0.8
        )

        XCTAssertEqual(point.x, 1)
        XCTAssertEqual(point.y, 0)
        XCTAssertEqual(point.confidence, 0.8, accuracy: 0.001)
    }
}
