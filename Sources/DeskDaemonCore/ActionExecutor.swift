import AppKit
import ApplicationServices
import CoreGraphics
import Foundation

public enum ActionExecutionStatus: Equatable, Sendable {
    case executed
    case denied(String)
    case failed(String)
    case ignored(String)
}

public struct ActionExecutionResult: Equatable, Sendable {
    public let status: ActionExecutionStatus
    public let message: String

    public init(status: ActionExecutionStatus, message: String) {
        self.status = status
        self.message = message
    }
}

public protocol AccessibilityTrustChecking: Sendable {
    func isTrusted() -> Bool
}

public struct SystemAccessibilityTrustChecker: AccessibilityTrustChecking {
    public init() {}

    public func isTrusted() -> Bool {
        AXIsProcessTrusted()
    }
}

public final class ActionExecutor: @unchecked Sendable {
    private let trustChecker: AccessibilityTrustChecking
    private let queue = DispatchQueue(label: "DeskDaemon.ActionExecutor")
    private var lastExecution: [UUID: Date] = [:]

    public init(trustChecker: AccessibilityTrustChecking = SystemAccessibilityTrustChecker()) {
        self.trustChecker = trustChecker
    }

    public func execute(event: GestureEvent, binding: ActionBinding, now: Date = Date()) async -> ActionExecutionResult {
        await withCheckedContinuation { continuation in
            queue.async {
                continuation.resume(returning: self.executeSync(event: event, binding: binding, now: now))
            }
        }
    }

    public func executeSync(event: GestureEvent, binding: ActionBinding, now: Date = Date()) -> ActionExecutionResult {
        guard binding.isEnabled else {
            return ActionExecutionResult(status: .ignored("Binding disabled"), message: "Binding disabled")
        }
        guard event.kind == binding.gestureKind else {
            return ActionExecutionResult(status: .ignored("Gesture mismatch"), message: "Gesture mismatch")
        }
        guard event.confidence >= binding.minimumConfidence else {
            return ActionExecutionResult(status: .ignored("Below confidence threshold"), message: "Below confidence threshold")
        }
        if let previous = lastExecution[binding.id] {
            let elapsedMs = now.timeIntervalSince(previous) * 1_000
            guard elapsedMs >= Double(binding.cooldownMs) else {
                return ActionExecutionResult(status: .ignored("Cooldown active"), message: "Cooldown active")
            }
        }

        switch binding.action {
        case .runNoOp:
            lastExecution[binding.id] = now
            return ActionExecutionResult(status: .executed, message: "No-op action executed")
        case .keyboardShortcut(let shortcut):
            guard trustChecker.isTrusted() else {
                return ActionExecutionResult(status: .denied("Accessibility permission missing"), message: "Accessibility permission missing")
            }
            guard postKeyboardShortcut(shortcut) else {
                return ActionExecutionResult(status: .failed("Unable to post keyboard shortcut"), message: "Keyboard shortcut failed")
            }
            lastExecution[binding.id] = now
            return ActionExecutionResult(status: .executed, message: "Keyboard shortcut executed")
        case .mediaKey(let mediaKey):
            guard trustChecker.isTrusted() else {
                return ActionExecutionResult(status: .denied("Accessibility permission missing"), message: "Accessibility permission missing")
            }
            guard postMediaKey(mediaKey) else {
                return ActionExecutionResult(status: .failed("Unable to post media key"), message: "Media key failed")
            }
            lastExecution[binding.id] = now
            return ActionExecutionResult(status: .executed, message: "Media key executed")
        case .mediaKeyPress(let mediaKey, let count):
            guard trustChecker.isTrusted() else {
                return ActionExecutionResult(status: .denied("Accessibility permission missing"), message: "Accessibility permission missing")
            }
            let safeCount = min(max(count, 1), 20)
            guard postMediaKey(mediaKey, count: safeCount) else {
                return ActionExecutionResult(status: .failed("Unable to post media key"), message: "Media key failed")
            }
            lastExecution[binding.id] = now
            return ActionExecutionResult(status: .executed, message: "Media key executed x\(safeCount)")
        case .systemAction(let systemAction):
            let result = executeSystemAction(systemAction)
            if result.status == .executed {
                lastExecution[binding.id] = now
            }
            return result
        case .openApplication(let bundleIdentifier):
            guard !bundleIdentifier.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                return ActionExecutionResult(status: .failed("Missing bundle identifier"), message: "Application launch failed")
            }
            guard let url = applicationURL(bundleIdentifier: bundleIdentifier) else {
                return ActionExecutionResult(status: .failed("Application not installed"), message: "Application not installed")
            }
            openApplication(at: url)
            lastExecution[binding.id] = now
            return ActionExecutionResult(status: .executed, message: "Application launch requested")
        }
    }

    private func executeSystemAction(_ action: SystemActionKind) -> ActionExecutionResult {
        switch action {
        case .missionControl:
            if let url = applicationURL(bundleIdentifier: "com.apple.exposelauncher") {
                openApplication(at: url)
                return ActionExecutionResult(status: .executed, message: "Mission Control opened")
            }
            return shortcutSystemAction(.init(key: .upArrow, modifiers: [.control]), message: "Mission Control shortcut sent")
        case .appWindows:
            return shortcutSystemAction(.init(key: .downArrow, modifiers: [.control]), message: "App Windows shortcut sent")
        case .desktopLeft:
            return shortcutSystemAction(.init(key: .leftArrow, modifiers: [.control]), message: "Desktop Left shortcut sent")
        case .desktopRight:
            return shortcutSystemAction(.init(key: .rightArrow, modifiers: [.control]), message: "Desktop Right shortcut sent")
        case .windowLeftHalf:
            return snapFocusedWindow(to: .left)
        case .windowRightHalf:
            return snapFocusedWindow(to: .right)
        case .spotlight:
            return shortcutSystemAction(.init(key: .space, modifiers: [.command]), message: "Spotlight shortcut sent")
        case .lockScreen:
            if runProcess(
                executablePath: "/System/Library/CoreServices/Menu Extras/User.menu/Contents/Resources/CGSession",
                arguments: ["-suspend"]
            ) {
                return ActionExecutionResult(status: .executed, message: "Lock screen requested")
            }
            return shortcutSystemAction(.init(key: .q, modifiers: [.control, .command]), message: "Lock Screen shortcut sent")
        case .screenshotToolbar:
            if let url = applicationURL(bundleIdentifier: "com.apple.screenshot.launcher") {
                openApplication(at: url)
                return ActionExecutionResult(status: .executed, message: "Screenshot toolbar opened")
            }
            return shortcutSystemAction(.init(key: .five, modifiers: [.shift, .command]), message: "Screenshot shortcut sent")
        case .showFinder:
            if let url = applicationURL(bundleIdentifier: "com.apple.finder") {
                openApplication(at: url)
                return ActionExecutionResult(status: .executed, message: "Finder opened")
            }
            NSWorkspace.shared.activateFileViewerSelecting([])
            return ActionExecutionResult(status: .executed, message: "Finder requested")
        }
    }

    private func shortcutSystemAction(_ shortcut: KeyboardShortcutDefinition, message: String) -> ActionExecutionResult {
        guard trustChecker.isTrusted() else {
            return ActionExecutionResult(status: .denied("Accessibility permission missing"), message: "Accessibility permission missing")
        }
        guard postKeyboardShortcut(shortcut) else {
            return ActionExecutionResult(status: .failed("Unable to post system shortcut"), message: "System shortcut failed")
        }
        return ActionExecutionResult(status: .executed, message: message)
    }

    private func postKeyboardShortcut(_ shortcut: KeyboardShortcutDefinition) -> Bool {
        guard let keyCode = KeyCodeMapper.keyCode(for: shortcut.key),
              let keyDown = CGEvent(keyboardEventSource: nil, virtualKey: keyCode, keyDown: true),
              let keyUp = CGEvent(keyboardEventSource: nil, virtualKey: keyCode, keyDown: false)
        else {
            return false
        }
        let flags = KeyCodeMapper.flags(for: shortcut.modifiers)
        keyDown.flags = flags
        keyUp.flags = flags
        keyDown.post(tap: .cghidEventTap)
        keyUp.post(tap: .cghidEventTap)
        return true
    }

    private func applicationURL(bundleIdentifier: String) -> URL? {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleIdentifier) {
            return url
        }
        guard let path = KnownApplicationPaths.path(for: bundleIdentifier) else {
            return nil
        }
        let url = URL(fileURLWithPath: path)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    private func openApplication(at url: URL) {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        NSWorkspace.shared.openApplication(at: url, configuration: configuration) { _, error in
            if let error {
                NSLog("DeskDaemon failed to open \(url.path): \(error.localizedDescription)")
            }
        }
    }

    private func runProcess(executablePath: String, arguments: [String]) -> Bool {
        guard FileManager.default.isExecutableFile(atPath: executablePath) else {
            return false
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executablePath)
        process.arguments = arguments
        do {
            try process.run()
            return true
        } catch {
            NSLog("DeskDaemon failed to run \(executablePath): \(error.localizedDescription)")
            return false
        }
    }

    private func postMediaKey(_ key: MediaKeyKind) -> Bool {
        guard let keyCode = MediaKeyCodeMapper.keyCode(for: key) else {
            return false
        }
        postMediaKey(keyCode, keyDown: true)
        postMediaKey(keyCode, keyDown: false)
        return true
    }

    private func postMediaKey(_ key: MediaKeyKind, count: Int) -> Bool {
        guard count > 0 else { return false }
        for _ in 0..<count {
            guard postMediaKey(key) else { return false }
            Thread.sleep(forTimeInterval: 0.035)
        }
        return true
    }

    private func postMediaKey(_ keyCode: Int, keyDown: Bool) {
        let flags = keyDown ? 0xA00 : 0xB00
        let data1 = (keyCode << 16) | flags
        let event = NSEvent.otherEvent(
            with: .systemDefined,
            location: .zero,
            modifierFlags: [],
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            subtype: 8,
            data1: data1,
            data2: -1
        )
        event?.cgEvent?.post(tap: .cghidEventTap)
    }

    private enum WindowHalf {
        case left
        case right
    }

    private func snapFocusedWindow(to half: WindowHalf) -> ActionExecutionResult {
        guard trustChecker.isTrusted() else {
            return ActionExecutionResult(status: .denied("Accessibility permission missing"), message: "Accessibility permission missing")
        }
        guard let application = targetApplicationForWindowSnap() else {
            return ActionExecutionResult(status: .failed("No frontmost application"), message: "Window snap failed")
        }

        let axApplication = AXUIElementCreateApplication(application.processIdentifier)
        if let window = focusedOrMainWindow(in: axApplication) {
            let targetFrame = targetFrameForFocusedWindow(window, half: half)
            if setWindow(window, frame: targetFrame) {
                let side = half == .left ? "left" : "right"
                return ActionExecutionResult(status: .executed, message: "Window snapped \(side)")
            }
        }

        if performWindowMenuSnap(application: application, half: half) {
            let side = half == .left ? "left" : "right"
            return ActionExecutionResult(status: .executed, message: "Window menu snap \(side) requested")
        }

        return ActionExecutionResult(status: .failed("Unable to move focused window"), message: "Window snap failed")
    }

    private func targetApplicationForWindowSnap() -> NSRunningApplication? {
        let ownPID = ProcessInfo.processInfo.processIdentifier
        if let frontmost = NSWorkspace.shared.frontmostApplication,
           frontmost.processIdentifier != ownPID,
           frontmost.bundleIdentifier != Bundle.main.bundleIdentifier {
            return frontmost
        }
        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        guard let windows = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else {
            return NSWorkspace.shared.frontmostApplication
        }
        for window in windows {
            guard let layer = window[kCGWindowLayer as String] as? Int, layer == 0,
                  let ownerPID = window[kCGWindowOwnerPID as String] as? pid_t,
                  ownerPID != ownPID,
                  let bounds = window[kCGWindowBounds as String] as? [String: CGFloat],
                  (bounds["Width"] ?? 0) > 120,
                  (bounds["Height"] ?? 0) > 120
            else {
                continue
            }
            if let application = NSRunningApplication(processIdentifier: ownerPID) {
                return application
            }
        }
        return NSWorkspace.shared.frontmostApplication
    }

    private func focusedOrMainWindow(in application: AXUIElement) -> CFTypeRef? {
        var windowReference: CFTypeRef?
        if AXUIElementCopyAttributeValue(application, kAXFocusedWindowAttribute as CFString, &windowReference) == .success,
           let windowReference {
            return windowReference
        }
        if AXUIElementCopyAttributeValue(application, kAXMainWindowAttribute as CFString, &windowReference) == .success,
           let windowReference {
            return windowReference
        }
        var windowsReference: CFTypeRef?
        guard AXUIElementCopyAttributeValue(application, kAXWindowsAttribute as CFString, &windowsReference) == .success,
              let windows = windowsReference as? [AXUIElement],
              let first = windows.first
        else {
            return nil
        }
        return first
    }

    private func targetFrameForFocusedWindow(_ window: CFTypeRef, half: WindowHalf) -> CGRect {
        let screen = screenForWindow(window) ?? NSScreen.main
        let visibleFrame = screen?.visibleFrame ?? NSScreen.screens.first?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        let width = floor(visibleFrame.width / 2)
        let x = half == .left ? visibleFrame.minX : visibleFrame.minX + width
        return CGRect(x: x, y: visibleFrame.minY, width: half == .left ? width : visibleFrame.maxX - x, height: visibleFrame.height)
    }

    private func screenForWindow(_ window: CFTypeRef) -> NSScreen? {
        guard let frame = currentWindowFrame(window) else {
            return NSScreen.main
        }
        let midpoint = CGPoint(x: frame.midX, y: frame.midY)
        return NSScreen.screens.first { $0.visibleFrame.contains(midpoint) } ?? NSScreen.main
    }

    private func currentWindowFrame(_ window: CFTypeRef) -> CGRect? {
        let element = window as! AXUIElement
        var positionValue: CFTypeRef?
        var sizeValue: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXPositionAttribute as CFString, &positionValue) == .success,
              AXUIElementCopyAttributeValue(element, kAXSizeAttribute as CFString, &sizeValue) == .success,
              let positionValue,
              let sizeValue
        else {
            return nil
        }
        var position = CGPoint.zero
        var size = CGSize.zero
        guard AXValueGetValue(positionValue as! AXValue, .cgPoint, &position),
              AXValueGetValue(sizeValue as! AXValue, .cgSize, &size)
        else {
            return nil
        }
        return CGRect(origin: position, size: size)
    }

    private func setWindow(_ window: CFTypeRef, frame: CGRect) -> Bool {
        let element = window as! AXUIElement
        var position = frame.origin
        var size = frame.size
        guard let positionValue = AXValueCreate(.cgPoint, &position),
              let sizeValue = AXValueCreate(.cgSize, &size)
        else {
            return false
        }
        let sizeResult = AXUIElementSetAttributeValue(element, kAXSizeAttribute as CFString, sizeValue)
        let positionResult = AXUIElementSetAttributeValue(element, kAXPositionAttribute as CFString, positionValue)
        let secondSizeResult = AXUIElementSetAttributeValue(element, kAXSizeAttribute as CFString, sizeValue)
        return positionResult == .success && (sizeResult == .success || secondSizeResult == .success)
    }

    private func performWindowMenuSnap(application: NSRunningApplication, half: WindowHalf) -> Bool {
        application.activate(options: [])
        Thread.sleep(forTimeInterval: 0.08)
        let axApplication = AXUIElementCreateApplication(application.processIdentifier)
        guard let menuBar = attribute(kAXMenuBarAttribute, from: axApplication),
              let windowMenuItem = child(in: menuBar, matchingAnyTitle: ["Window"])
        else {
            return false
        }
        AXUIElementPerformAction(windowMenuItem, kAXPressAction as CFString)
        Thread.sleep(forTimeInterval: 0.05)
        guard let windowMenu = attribute("AXMenu", from: windowMenuItem) else {
            return false
        }
        let titleCandidates: [String]
        switch half {
        case .left:
            titleCandidates = [
                "Move Window to Left Side of Screen",
                "Tile Window to Left of Screen",
                "Left"
            ]
        case .right:
            titleCandidates = [
                "Move Window to Right Side of Screen",
                "Tile Window to Right of Screen",
                "Right"
            ]
        }
        guard let item = descendant(in: windowMenu, matchingAnyTitle: titleCandidates) else {
            return false
        }
        return AXUIElementPerformAction(item, kAXPressAction as CFString) == .success
    }

    private func attribute(_ name: String, from element: AXUIElement) -> AXUIElement? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success else {
            return nil
        }
        return value as! AXUIElement?
    }

    private func child(in element: AXUIElement, matchingAnyTitle candidates: [String]) -> AXUIElement? {
        children(of: element).first { child in
            guard let title = title(of: child) else { return false }
            return candidates.contains { title.caseInsensitiveCompare($0) == .orderedSame }
        }
    }

    private func descendant(in element: AXUIElement, matchingAnyTitle candidates: [String]) -> AXUIElement? {
        for child in children(of: element) {
            if let title = title(of: child), titleMatches(title, candidates: candidates) {
                return child
            }
            if let nestedMenu = attribute("AXMenu", from: child),
               let match = descendant(in: nestedMenu, matchingAnyTitle: candidates) {
                return match
            }
            if let match = descendant(in: child, matchingAnyTitle: candidates) {
                return match
            }
        }
        return nil
    }

    private func children(of element: AXUIElement) -> [AXUIElement] {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &value) == .success,
              let children = value as? [AXUIElement]
        else {
            return []
        }
        return children
    }

    private func title(of element: AXUIElement) -> String? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXTitleAttribute as CFString, &value) == .success else {
            return nil
        }
        return value as? String
    }

    private func titleMatches(_ title: String, candidates: [String]) -> Bool {
        let normalizedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return candidates.contains { candidate in
            let normalizedCandidate = candidate.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            return normalizedTitle == normalizedCandidate || normalizedTitle.contains(normalizedCandidate)
        }
    }
}

public enum KnownApplicationPaths {
    public static func path(for bundleIdentifier: String) -> String? {
        switch bundleIdentifier {
        case "com.apple.finder":
            "/System/Library/CoreServices/Finder.app"
        case "com.apple.exposelauncher":
            "/System/Applications/Mission Control.app"
        case "com.apple.Safari":
            "/Applications/Safari.app"
        case "com.apple.Terminal":
            "/System/Applications/Utilities/Terminal.app"
        case "com.apple.systempreferences":
            "/System/Applications/System Settings.app"
        case "com.apple.ActivityMonitor":
            "/System/Applications/Utilities/Activity Monitor.app"
        case "com.apple.TextEdit":
            "/System/Applications/TextEdit.app"
        case "com.apple.calculator":
            "/System/Applications/Calculator.app"
        case "com.apple.screenshot.launcher":
            "/System/Applications/Utilities/Screenshot.app"
        default:
            nil
        }
    }
}

public enum KeyCodeMapper {
    public static func keyCode(for key: KeyboardKey) -> CGKeyCode? {
        switch key {
        case .a: 0
        case .s: 1
        case .d: 2
        case .f: 3
        case .h: 4
        case .g: 5
        case .z: 6
        case .x: 7
        case .c: 8
        case .v: 9
        case .b: 11
        case .q: 12
        case .w: 13
        case .e: 14
        case .r: 15
        case .y: 16
        case .t: 17
        case .one: 18
        case .two: 19
        case .three: 20
        case .four: 21
        case .six: 22
        case .five: 23
        case .zero: 29
        case .nine: 25
        case .seven: 26
        case .eight: 28
        case .o: 31
        case .u: 32
        case .i: 34
        case .p: 35
        case .l: 37
        case .j: 38
        case .k: 40
        case .n: 45
        case .m: 46
        case .space: 49
        case .tab: 48
        case .returnKey: 36
        case .escape: 53
        case .leftArrow: 123
        case .rightArrow: 124
        case .downArrow: 125
        case .upArrow: 126
        }
    }

    public static func flags(for modifiers: Set<ModifierKey>) -> CGEventFlags {
        var flags = CGEventFlags()
        if modifiers.contains(.command) { flags.insert(.maskCommand) }
        if modifiers.contains(.option) { flags.insert(.maskAlternate) }
        if modifiers.contains(.control) { flags.insert(.maskControl) }
        if modifiers.contains(.shift) { flags.insert(.maskShift) }
        return flags
    }
}

public enum MediaKeyCodeMapper {
    public static func keyCode(for key: MediaKeyKind) -> Int? {
        switch key {
        case .volumeUp: 0
        case .volumeDown: 1
        case .mute: 7
        case .playPause: 16
        case .next: 17
        case .previous: 18
        }
    }
}
