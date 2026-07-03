import DeskDaemonCore
import AppKit
import Combine
import Foundation
import SwiftUI

@MainActor
final class AppController: ObservableObject {
    @Published private(set) var permissionService = PermissionService()
    @Published private(set) var diagnostics = DiagnosticsStore()
    @Published private(set) var bindingStore: BindingStore
    @Published private(set) var captureService = CameraCaptureService()
    @Published var lastError: ErrorSummary?

    private let handPoseService: HandPoseService
    private let gestureEngine: GestureEngine
    private let actionExecutor = ActionExecutor()
    private var cancellables: Set<AnyCancellable> = []

    var captureState: CaptureState { captureService.state }
    var isCaptureRunning: Bool { captureService.state == .running }

    init() {
        let settingsURL = (try? BindingStore.defaultFileURL()) ?? URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("deskdaemon-settings.json")
        let store = BindingStore(fileURL: settingsURL)
        self.bindingStore = store
        self.handPoseService = HandPoseService(minimumConfidence: store.settings.gestureThresholds.minimumLandmarkConfidence)
        self.gestureEngine = GestureEngine(configuration: GestureEngineConfiguration(thresholds: store.settings.gestureThresholds))
        forwardServiceChanges()
        observeAppActivation()
        wirePipeline()
    }

    func refreshPermissions() {
        permissionService.refresh()
        diagnostics.recordPermission(
            "Permissions refreshed",
            detail: permissionDetail()
        )
    }

    func requestCamera() {
        Task {
            let status = await permissionService.requestCameraAccess()
            diagnostics.recordPermission(
                "Camera permission: \(status.rawValue)",
                detail: permissionDetail()
            )
        }
    }

    func requestAccessibility() {
        permissionService.requestAccessibilityPrompt()
        diagnostics.recordPermission(
            "Accessibility permission prompt opened",
            detail: permissionDetail()
        )
        Task {
            let status = await permissionService.refreshAccessibilityForPermissionRoundTrip()
            diagnostics.recordPermission(
                "Accessibility permission: \(status.rawValue)",
                detail: permissionDetail()
            )
        }
    }

    func toggleCapture() {
        if isCaptureRunning {
            stopCapture()
        } else {
            startCapture()
        }
    }

    func startCapture() {
        permissionService.refresh()
        guard permissionService.state.camera.isGranted else {
            let error = ErrorSummary(title: "Camera permission missing", detail: "Grant Camera access before starting capture.")
            lastError = error
            diagnostics.recordError(error)
            return
        }
        captureService.start()
    }

    func stopCapture() {
        captureService.stop()
    }

    func updateBinding(_ binding: ActionBinding) {
        do {
            try bindingStore.updateBinding(binding)
            diagnostics.record(DiagnosticsEvent(
                kind: .settings,
                message: "Binding updated: \(binding.gestureKind.rawValue)",
                detail: bindingDetail(binding)
            ))
            refreshEngineConfiguration()
        } catch {
            let summary = ErrorSummary(title: "Binding validation failed", detail: error.localizedDescription)
            lastError = summary
            diagnostics.recordError(summary)
        }
    }

    func resetSettings() {
        do {
            try bindingStore.resetToDefaults()
            diagnostics.record(DiagnosticsEvent(
                kind: .settings,
                message: "Settings reset",
                detail: thresholdsDetail(bindingStore.settings.gestureThresholds)
            ))
            refreshEngineConfiguration()
        } catch {
            let summary = ErrorSummary(title: "Settings reset failed", detail: error.localizedDescription)
            lastError = summary
            diagnostics.recordError(summary)
        }
    }

    private func refreshEngineConfiguration() {
        let thresholds = bindingStore.settings.gestureThresholds
        gestureEngine.update(configuration: GestureEngineConfiguration(thresholds: thresholds))
        handPoseService.updateMinimumConfidence(thresholds.minimumLandmarkConfidence)
    }

    private func forwardServiceChanges() {
        permissionService.objectWillChange
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)
        diagnostics.objectWillChange
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)
        bindingStore.objectWillChange
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)
        captureService.objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)
    }

    private func observeAppActivation() {
        NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)
            .sink { [weak self] _ in
                Task { @MainActor in
                    self?.permissionService.refresh()
                }
            }
            .store(in: &cancellables)
    }

    private func wirePipeline() {
        captureService.onFrame = { [weak handPoseService] sampleBuffer in
            handPoseService?.process(sampleBuffer)
        }

        handPoseService.onError = { [weak self] summary in
            Task { @MainActor in
                self?.lastError = summary
                self?.diagnostics.recordError(summary)
            }
        }

        handPoseService.onLandmarkFrame = { [weak self] frame in
            Task { @MainActor in
                guard let self else { return }
                self.diagnostics.recordFrame(timestamp: frame.timestamp, latencyMs: frame.sourceLatencyMs)
                let events = self.gestureEngine.process(frame)
                for event in events {
                    self.diagnostics.recordGesture(event)
                    guard let binding = self.bindingStore.binding(for: event) else {
                        self.diagnostics.recordAction(
                            "No enabled binding for \(event.kind.rawValue)",
                            detail: "gestureConfidence=\(Self.format(event.confidence)); enabledBindings=\(self.enabledBindingCount())",
                            event: event
                        )
                        continue
                    }
                    Task {
                        let result = await self.actionExecutor.execute(event: event, binding: binding, now: Date())
                        await MainActor.run {
                            self.recordActionResult(result, binding: binding, event: event)
                        }
                    }
                }
            }
        }
    }

    private func recordActionResult(_ result: ActionExecutionResult, binding: ActionBinding, event: GestureEvent) {
        let detail = [
            "status=\(result.status.diagnosticsLabel)",
            bindingDetail(binding),
            "gestureConfidence=\(Self.format(event.confidence))"
        ].joined(separator: "\n")
        switch result.status {
        case .executed:
            diagnostics.recordAction(result.message, detail: detail, event: event)
        case .denied(let reason), .failed(let reason), .ignored(let reason):
            diagnostics.recordAction(result.message, detail: "\(detail)\nreason=\(reason)", event: event)
        }
    }

    private func permissionDetail() -> String {
        "camera=\(permissionService.state.camera.rawValue)\naccessibility=\(permissionService.state.accessibility.rawValue)"
    }

    private func bindingDetail(_ binding: ActionBinding) -> String {
        [
            "bindingId=\(binding.id.uuidString)",
            "gesture=\(binding.gestureKind.rawValue)",
            "enabled=\(binding.isEnabled)",
            "action=\(binding.action.diagnosticsLabel)",
            "cooldownMs=\(binding.cooldownMs)",
            "minimumConfidence=\(Self.format(binding.minimumConfidence))"
        ].joined(separator: "\n")
    }

    private func thresholdsDetail(_ thresholds: GestureThresholds) -> String {
        [
            "minimumLandmarkConfidence=\(Self.format(thresholds.minimumLandmarkConfidence))",
            "minimumGestureConfidence=\(Self.format(thresholds.minimumGestureConfidence))",
            "requiredStableFrames=\(thresholds.requiredStableFrames)",
            "swipeVelocity=\(Self.format(thresholds.swipeVelocity))",
            "pinchDistance=\(Self.format(thresholds.pinchDistance))",
            "holdDurationMs=\(thresholds.holdDurationMs)",
            "defaultEventCooldownMs=\(thresholds.defaultEventCooldownMs)"
        ].joined(separator: "\n")
    }

    private func enabledBindingCount() -> Int {
        bindingStore.settings.bindings.filter(\.isEnabled).count
    }

    private static func format(_ value: Double) -> String {
        String(format: "%.3f", value)
    }
}

private extension ActionExecutionStatus {
    var diagnosticsLabel: String {
        switch self {
        case .executed:
            "executed"
        case .denied:
            "denied"
        case .failed:
            "failed"
        case .ignored:
            "ignored"
        }
    }
}

private extension ActionDefinition {
    var diagnosticsLabel: String {
        switch self {
        case .keyboardShortcut(let shortcut):
            let modifiers = shortcut.modifiers.map(\.rawValue).sorted().joined(separator: "+")
            return modifiers.isEmpty ? "keyboardShortcut(\(shortcut.key.rawValue))" : "keyboardShortcut(\(modifiers)+\(shortcut.key.rawValue))"
        case .mediaKey(let key):
            return "mediaKey(\(key.rawValue))"
        case .mediaKeyPress(let key, let count):
            return "mediaKeyPress(\(key.rawValue), count:\(count))"
        case .systemAction(let action):
            return "systemAction(\(action.rawValue))"
        case .openApplication(let bundleIdentifier):
            return "openApplication(\(bundleIdentifier))"
        case .runNoOp:
            return "runNoOp"
        }
    }
}
