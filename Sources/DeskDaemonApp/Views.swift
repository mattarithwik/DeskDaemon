import DeskDaemonCore
import SwiftUI

struct MenuBarView: View {
    @EnvironmentObject private var controller: AppController
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Image(systemName: controller.isCaptureRunning ? "hand.raised.fill" : "hand.raised")
                    .foregroundStyle(controller.isCaptureRunning ? .green : .secondary)
                VStack(alignment: .leading) {
                    Text("Desk Daemon")
                        .font(.headline)
                    Text(controller.captureState.label)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }

            Button {
                controller.toggleCapture()
            } label: {
                Label(controller.isCaptureRunning ? "Stop Capture" : "Start Capture", systemImage: controller.isCaptureRunning ? "stop.fill" : "play.fill")
            }

            Divider()

            Button {
                openWindow(id: "settings")
            } label: {
                Label("Settings", systemImage: "gearshape")
            }

            Button {
                openWindow(id: "diagnostics")
            } label: {
                Label("Diagnostics", systemImage: "waveform.path.ecg")
            }

            Divider()

            Button("Quit") {
                NSApplication.shared.terminate(nil)
            }
        }
        .padding()
        .frame(width: 280)
    }
}

struct SettingsView: View {
    @EnvironmentObject private var controller: AppController

    var body: some View {
        TabView {
            PermissionsPane()
                .tabItem {
                    Label("Permissions", systemImage: "lock.shield")
                }
            CapturePane()
                .tabItem {
                    Label("Capture", systemImage: "camera")
                }
            BindingsPane()
                .tabItem {
                    Label("Bindings", systemImage: "slider.horizontal.3")
                }
            DiagnosticsPane()
                .tabItem {
                    Label("Diagnostics", systemImage: "list.bullet.rectangle")
                }
        }
        .padding(18)
        .frame(minWidth: 920, minHeight: 620)
        .background(Color(nsColor: .windowBackgroundColor))
    }
}

struct PermissionsPane: View {
    @EnvironmentObject private var controller: AppController

    var body: some View {
        Form {
            Section("Camera") {
                HStack {
                    Text("Status")
                    Spacer()
                    StatusBadge(status: controller.permissionService.state.camera)
                }
                HStack {
                    Button {
                        controller.requestCamera()
                    } label: {
                        Label("Request Camera", systemImage: "camera.badge.ellipsis")
                    }
                    Button {
                        controller.permissionService.openCameraSettings()
                    } label: {
                        Label("Open Settings", systemImage: "gearshape")
                    }
                }
            }

            Section("Accessibility") {
                HStack {
                    Text("Status")
                    Spacer()
                    StatusBadge(status: controller.permissionService.state.accessibility)
                }
                HStack {
                    Button {
                        controller.requestAccessibility()
                    } label: {
                        Label("Request Accessibility", systemImage: "hand.raised")
                    }
                    Button {
                        controller.permissionService.openAccessibilitySettings()
                    } label: {
                        Label("Open Settings", systemImage: "gearshape")
                    }
                }
            }

            Section {
                Button {
                    controller.refreshPermissions()
                } label: {
                    Label("Refresh Permissions", systemImage: "arrow.clockwise")
                }
            }
        }
        .formStyle(.grouped)
    }
}

struct CapturePane: View {
    @EnvironmentObject private var controller: AppController

    var body: some View {
        Form {
            Section("Capture") {
                HStack {
                    Text("State")
                    Spacer()
                    Text(controller.captureState.label)
                        .foregroundStyle(.secondary)
                }
                Toggle("Capture Enabled", isOn: Binding(
                    get: { controller.isCaptureRunning },
                    set: { _ in controller.toggleCapture() }
                ))
            }

            if let error = controller.lastError {
                Section("Latest Error") {
                    Text(error.title)
                        .font(.headline)
                    Text(error.detail)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
    }
}

struct BindingsPane: View {
    @EnvironmentObject private var controller: AppController

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Gesture Bindings")
                    .font(.title2.bold())
                Spacer()
                Button("Reset") {
                    controller.resetSettings()
                }
            }

            List {
                ForEach(controller.bindingStore.settings.bindings) { binding in
                    BindingRow(binding: binding) { updated in
                        controller.updateBinding(updated)
                    }
                    .listRowSeparator(.hidden)
                    .listRowInsets(EdgeInsets(top: 6, leading: 8, bottom: 6, trailing: 8))
                }
            }
            .listStyle(.plain)
        }
    }
}

struct BindingRow: View {
    @State private var draft: ActionBinding
    let onChange: (ActionBinding) -> Void

    init(binding: ActionBinding, onChange: @escaping (ActionBinding) -> Void) {
        self._draft = State(initialValue: binding)
        self.onChange = onChange
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                Image(systemName: draft.isEnabled ? "hand.raised.fill" : "hand.raised")
                    .font(.title3)
                    .foregroundStyle(draft.isEnabled ? .green : .secondary)
                    .frame(width: 26)

                VStack(alignment: .leading, spacing: 2) {
                    Text(draft.gestureKind.rawValue)
                        .font(.headline)
                    Text(draft.isEnabled ? "Enabled" : "Disabled")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Spacer()

                Toggle("Enabled", isOn: $draft.isEnabled)
                    .toggleStyle(.switch)
                    .onChange(of: draft.isEnabled) { _, _ in onChange(draft) }
            }

            HStack(spacing: 18) {
                Picker("Action", selection: actionSelection) {
                    ForEach(ActionSelection.allCases) { selection in
                        Text(selection.title).tag(selection)
                    }
                }
                .frame(minWidth: 230, idealWidth: 280)

                Stepper("Cooldown \(draft.cooldownMs) ms", value: $draft.cooldownMs, in: 0...5_000, step: 100)
                    .frame(width: 190, alignment: .leading)
                    .onChange(of: draft.cooldownMs) { _, _ in onChange(draft) }

                HStack(spacing: 8) {
                    Text("Confidence")
                        .foregroundStyle(.secondary)
                    Slider(value: $draft.minimumConfidence, in: 0...1, step: 0.05)
                        .frame(width: 120)
                    Text(draft.minimumConfidence, format: .number.precision(.fractionLength(2)))
                        .monospacedDigit()
                        .frame(width: 42)
                }
                .onChange(of: draft.minimumConfidence) { _, _ in onChange(draft) }
            }
        }
        .padding(12)
        .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 8))
    }

    private var actionSelection: Binding<ActionSelection> {
        Binding {
            ActionSelection(action: draft.action)
        } set: { selection in
            draft.action = selection.action
            onChange(draft)
        }
    }
}

enum ActionSelection: String, CaseIterable, Hashable, Identifiable {
    case noOp
    case missionControl
    case appWindows
    case leftDesktop
    case rightDesktop
    case windowLeftHalf
    case windowRightHalf
    case spotlight
    case lockScreen
    case screenshotToolbar
    case copy
    case paste
    case escape
    case nextSlide
    case previousSlide
    case openFinder
    case openSafari
    case openTerminal
    case openSystemSettings
    case openActivityMonitor
    case openTextEdit
    case openCalculator
    case mediaPlayPause
    case mediaNext
    case mediaPrevious
    case mediaVolumeUp
    case mediaVolumeUp3
    case mediaVolumeUp5
    case mediaVolumeUp10
    case mediaVolumeDown
    case mediaVolumeDown3
    case mediaVolumeDown5
    case mediaVolumeDown10
    case mediaMute

    var id: String { rawValue }

    var title: String {
        switch self {
        case .noOp: "No-op"
        case .missionControl: "Mission Control"
        case .appWindows: "App Windows"
        case .leftDesktop: "Desktop Left"
        case .rightDesktop: "Desktop Right"
        case .windowLeftHalf: "Window Left Half"
        case .windowRightHalf: "Window Right Half"
        case .spotlight: "Spotlight"
        case .lockScreen: "Lock Screen"
        case .screenshotToolbar: "Screenshot Toolbar"
        case .copy: "Copy"
        case .paste: "Paste"
        case .escape: "Escape"
        case .nextSlide: "Next Slide / Right"
        case .previousSlide: "Previous Slide / Left"
        case .openFinder: "Open Finder"
        case .openSafari: "Open Safari"
        case .openTerminal: "Open Terminal"
        case .openSystemSettings: "Open System Settings"
        case .openActivityMonitor: "Open Activity Monitor"
        case .openTextEdit: "Open TextEdit"
        case .openCalculator: "Open Calculator"
        case .mediaPlayPause: "Media Play/Pause"
        case .mediaNext: "Media Next"
        case .mediaPrevious: "Media Previous"
        case .mediaVolumeUp: "Volume Up x1"
        case .mediaVolumeUp3: "Volume Up x3"
        case .mediaVolumeUp5: "Volume Up x5"
        case .mediaVolumeUp10: "Volume Up x10"
        case .mediaVolumeDown: "Volume Down x1"
        case .mediaVolumeDown3: "Volume Down x3"
        case .mediaVolumeDown5: "Volume Down x5"
        case .mediaVolumeDown10: "Volume Down x10"
        case .mediaMute: "Mute"
        }
    }

    init(action: ActionDefinition) {
        switch action {
        case .systemAction(.missionControl):
            self = .missionControl
        case .systemAction(.appWindows):
            self = .appWindows
        case .systemAction(.desktopLeft):
            self = .leftDesktop
        case .systemAction(.desktopRight):
            self = .rightDesktop
        case .systemAction(.windowLeftHalf):
            self = .windowLeftHalf
        case .systemAction(.windowRightHalf):
            self = .windowRightHalf
        case .systemAction(.spotlight):
            self = .spotlight
        case .systemAction(.lockScreen):
            self = .lockScreen
        case .systemAction(.screenshotToolbar):
            self = .screenshotToolbar
        case .systemAction(.showFinder):
            self = .openFinder
        case .keyboardShortcut(let shortcut) where shortcut.key == .upArrow && shortcut.modifiers == [.control]:
            self = .missionControl
        case .keyboardShortcut(let shortcut) where shortcut.key == .downArrow && shortcut.modifiers == [.control]:
            self = .appWindows
        case .keyboardShortcut(let shortcut) where shortcut.key == .leftArrow && shortcut.modifiers == [.control]:
            self = .leftDesktop
        case .keyboardShortcut(let shortcut) where shortcut.key == .rightArrow && shortcut.modifiers == [.control]:
            self = .rightDesktop
        case .keyboardShortcut(let shortcut) where shortcut.key == .space && shortcut.modifiers == [.command]:
            self = .spotlight
        case .keyboardShortcut(let shortcut) where shortcut.key == .q && shortcut.modifiers == [.control, .command]:
            self = .lockScreen
        case .keyboardShortcut(let shortcut) where shortcut.key == .five && shortcut.modifiers == [.shift, .command]:
            self = .screenshotToolbar
        case .keyboardShortcut(let shortcut) where shortcut.key == .c && shortcut.modifiers == [.command]:
            self = .copy
        case .keyboardShortcut(let shortcut) where shortcut.key == .v && shortcut.modifiers == [.command]:
            self = .paste
        case .keyboardShortcut(let shortcut) where shortcut.key == .escape && shortcut.modifiers.isEmpty:
            self = .escape
        case .keyboardShortcut(let shortcut) where shortcut.key == .rightArrow && shortcut.modifiers.isEmpty:
            self = .nextSlide
        case .keyboardShortcut(let shortcut) where shortcut.key == .leftArrow && shortcut.modifiers.isEmpty:
            self = .previousSlide
        case .openApplication(let bundleIdentifier) where bundleIdentifier == "com.apple.finder":
            self = .openFinder
        case .openApplication(let bundleIdentifier) where bundleIdentifier == "com.apple.Safari":
            self = .openSafari
        case .openApplication(let bundleIdentifier) where bundleIdentifier == "com.apple.Terminal":
            self = .openTerminal
        case .openApplication(let bundleIdentifier) where bundleIdentifier == "com.apple.systempreferences":
            self = .openSystemSettings
        case .openApplication(let bundleIdentifier) where bundleIdentifier == "com.apple.ActivityMonitor":
            self = .openActivityMonitor
        case .openApplication(let bundleIdentifier) where bundleIdentifier == "com.apple.TextEdit":
            self = .openTextEdit
        case .openApplication(let bundleIdentifier) where bundleIdentifier == "com.apple.calculator":
            self = .openCalculator
        case .mediaKey(.playPause):
            self = .mediaPlayPause
        case .mediaKey(.next):
            self = .mediaNext
        case .mediaKey(.previous):
            self = .mediaPrevious
        case .mediaKey(.volumeUp):
            self = .mediaVolumeUp
        case .mediaKey(.volumeDown):
            self = .mediaVolumeDown
        case .mediaKeyPress(.volumeUp, let count):
            self = Self.volumeUpSelection(count: count)
        case .mediaKeyPress(.volumeDown, let count):
            self = Self.volumeDownSelection(count: count)
        case .mediaKey(.mute):
            self = .mediaMute
        default:
            self = .noOp
        }
    }

    var action: ActionDefinition {
        switch self {
        case .noOp:
            .runNoOp
        case .missionControl:
            .systemAction(.missionControl)
        case .appWindows:
            .systemAction(.appWindows)
        case .leftDesktop:
            .systemAction(.desktopLeft)
        case .rightDesktop:
            .systemAction(.desktopRight)
        case .windowLeftHalf:
            .systemAction(.windowLeftHalf)
        case .windowRightHalf:
            .systemAction(.windowRightHalf)
        case .spotlight:
            .systemAction(.spotlight)
        case .lockScreen:
            .systemAction(.lockScreen)
        case .screenshotToolbar:
            .systemAction(.screenshotToolbar)
        case .copy:
            .keyboardShortcut(KeyboardShortcutDefinition(key: .c, modifiers: [.command]))
        case .paste:
            .keyboardShortcut(KeyboardShortcutDefinition(key: .v, modifiers: [.command]))
        case .escape:
            .keyboardShortcut(KeyboardShortcutDefinition(key: .escape))
        case .nextSlide:
            .keyboardShortcut(KeyboardShortcutDefinition(key: .rightArrow))
        case .previousSlide:
            .keyboardShortcut(KeyboardShortcutDefinition(key: .leftArrow))
        case .openFinder:
            .systemAction(.showFinder)
        case .openSafari:
            .openApplication(bundleIdentifier: "com.apple.Safari")
        case .openTerminal:
            .openApplication(bundleIdentifier: "com.apple.Terminal")
        case .openSystemSettings:
            .openApplication(bundleIdentifier: "com.apple.systempreferences")
        case .openActivityMonitor:
            .openApplication(bundleIdentifier: "com.apple.ActivityMonitor")
        case .openTextEdit:
            .openApplication(bundleIdentifier: "com.apple.TextEdit")
        case .openCalculator:
            .openApplication(bundleIdentifier: "com.apple.calculator")
        case .mediaPlayPause:
            .mediaKey(.playPause)
        case .mediaNext:
            .mediaKey(.next)
        case .mediaPrevious:
            .mediaKey(.previous)
        case .mediaVolumeUp:
            .mediaKeyPress(.volumeUp, count: 1)
        case .mediaVolumeUp3:
            .mediaKeyPress(.volumeUp, count: 3)
        case .mediaVolumeUp5:
            .mediaKeyPress(.volumeUp, count: 5)
        case .mediaVolumeUp10:
            .mediaKeyPress(.volumeUp, count: 10)
        case .mediaVolumeDown:
            .mediaKeyPress(.volumeDown, count: 1)
        case .mediaVolumeDown3:
            .mediaKeyPress(.volumeDown, count: 3)
        case .mediaVolumeDown5:
            .mediaKeyPress(.volumeDown, count: 5)
        case .mediaVolumeDown10:
            .mediaKeyPress(.volumeDown, count: 10)
        case .mediaMute:
            .mediaKey(.mute)
        }
    }

    private static func volumeUpSelection(count: Int) -> ActionSelection {
        switch count {
        case 10...:
            .mediaVolumeUp10
        case 5..<10:
            .mediaVolumeUp5
        case 3..<5:
            .mediaVolumeUp3
        default:
            .mediaVolumeUp
        }
    }

    private static func volumeDownSelection(count: Int) -> ActionSelection {
        switch count {
        case 10...:
            .mediaVolumeDown10
        case 5..<10:
            .mediaVolumeDown5
        case 3..<5:
            .mediaVolumeDown3
        default:
            .mediaVolumeDown
        }
    }
}

struct DiagnosticsPane: View {
    @EnvironmentObject private var controller: AppController

    var body: some View {
        DiagnosticsView()
            .environmentObject(controller)
    }
}

struct DiagnosticsView: View {
    @EnvironmentObject private var controller: AppController

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 24) {
                MetricTile(label: "Frame Rate", value: controller.diagnostics.frameRate.map { String(format: "%.1f fps", $0) } ?? "-")
                MetricTile(label: "Latency", value: controller.diagnostics.latestDetectionLatencyMs.map { String(format: "%.1f ms", $0) } ?? "-")
                MetricTile(label: "Frames", value: "\(controller.diagnostics.processedFrameCount)")
                MetricTile(label: "Latest Gesture", value: controller.diagnostics.latestGesture?.kind.rawValue ?? "-")
                MetricTile(label: "Latest Action", value: controller.diagnostics.latestActionMessage ?? "-")
            }

            List(controller.diagnostics.events) { event in
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(event.kind.rawValue)
                            .font(.caption.bold())
                            .foregroundStyle(.secondary)
                        Text(event.timestamp, style: .time)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Text(event.message)
                    if let detail = event.detail {
                        Text(detail)
                            .font(.caption)
                            .monospaced()
                            .textSelection(.enabled)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 3)
            }
        }
        .padding()
    }
}

struct MetricTile: View {
    let label: String
    let value: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.headline)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct StatusBadge: View {
    let status: PermissionStatus

    var body: some View {
        Label(status.rawValue, systemImage: status.isGranted ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
            .foregroundStyle(status.isGranted ? .green : .orange)
    }
}
