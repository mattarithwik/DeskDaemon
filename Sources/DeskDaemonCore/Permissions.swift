import AppKit
import ApplicationServices
import AVFoundation
import Foundation

public enum PermissionStatus: String, Codable, Equatable, Sendable {
    case notDetermined
    case authorized
    case denied
    case restricted
    case unknown

    public var isGranted: Bool { self == .authorized }
}

public struct PermissionState: Codable, Equatable, Sendable {
    public var camera: PermissionStatus
    public var accessibility: PermissionStatus

    public init(camera: PermissionStatus, accessibility: PermissionStatus) {
        self.camera = camera
        self.accessibility = accessibility
    }
}

@MainActor
public final class PermissionService: ObservableObject {
    @Published public private(set) var state: PermissionState

    public init() {
        self.state = PermissionState(
            camera: Self.currentCameraStatus(),
            accessibility: Self.currentAccessibilityStatus()
        )
    }

    public func refresh() {
        state = PermissionState(
            camera: Self.currentCameraStatus(),
            accessibility: Self.currentAccessibilityStatus()
        )
    }

    public func requestCameraAccess() async -> PermissionStatus {
        let granted = await AVCaptureDevice.requestAccess(for: .video)
        await MainActor.run {
            state.camera = granted ? .authorized : Self.currentCameraStatus()
        }
        return state.camera
    }

    public func requestAccessibilityPrompt() {
        let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        AXIsProcessTrustedWithOptions(options)
        refresh()
    }

    public func refreshAccessibilityForPermissionRoundTrip() async -> PermissionStatus {
        for _ in 0..<20 {
            refresh()
            if state.accessibility.isGranted {
                return state.accessibility
            }
            try? await Task.sleep(for: .milliseconds(500))
        }
        refresh()
        return state.accessibility
    }

    public func openCameraSettings() {
        openSettings(path: "x-apple.systempreferences:com.apple.preference.security?Privacy_Camera")
    }

    public func openAccessibilitySettings() {
        openSettings(path: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")
    }

    public static func currentCameraStatus() -> PermissionStatus {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .notDetermined: .notDetermined
        case .authorized: .authorized
        case .denied: .denied
        case .restricted: .restricted
        @unknown default: .unknown
        }
    }

    public static func currentAccessibilityStatus() -> PermissionStatus {
        AXIsProcessTrusted() ? .authorized : .denied
    }

    private func openSettings(path: String) {
        guard let url = URL(string: path) else { return }
        NSWorkspace.shared.open(url)
    }
}
