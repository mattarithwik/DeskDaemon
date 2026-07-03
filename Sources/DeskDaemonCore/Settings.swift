import Foundation

public struct GestureThresholds: Codable, Equatable, Sendable {
    public var minimumLandmarkConfidence: Double
    public var minimumGestureConfidence: Double
    public var swipeVelocity: Double
    public var pinchDistance: Double
    public var holdDurationMs: Int
    public var defaultEventCooldownMs: Int
    public var requiredStableFrames: Int

    public init(
        minimumLandmarkConfidence: Double = 0.45,
        minimumGestureConfidence: Double = 0.85,
        swipeVelocity: Double = 0.58,
        pinchDistance: Double = 0.08,
        holdDurationMs: Int = 450,
        defaultEventCooldownMs: Int = 1_200,
        requiredStableFrames: Int = 4
    ) {
        self.minimumLandmarkConfidence = minimumLandmarkConfidence
        self.minimumGestureConfidence = minimumGestureConfidence
        self.swipeVelocity = swipeVelocity
        self.pinchDistance = pinchDistance
        self.holdDurationMs = holdDurationMs
        self.defaultEventCooldownMs = defaultEventCooldownMs
        self.requiredStableFrames = requiredStableFrames
    }

    private enum CodingKeys: String, CodingKey {
        case minimumLandmarkConfidence
        case minimumGestureConfidence
        case swipeVelocity
        case pinchDistance
        case holdDurationMs
        case defaultEventCooldownMs
        case requiredStableFrames
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.minimumLandmarkConfidence = try container.decodeIfPresent(Double.self, forKey: .minimumLandmarkConfidence) ?? 0.45
        self.minimumGestureConfidence = try container.decodeIfPresent(Double.self, forKey: .minimumGestureConfidence) ?? 0.85
        self.swipeVelocity = try container.decodeIfPresent(Double.self, forKey: .swipeVelocity) ?? 0.58
        self.pinchDistance = try container.decodeIfPresent(Double.self, forKey: .pinchDistance) ?? 0.08
        self.holdDurationMs = try container.decodeIfPresent(Int.self, forKey: .holdDurationMs) ?? 450
        self.defaultEventCooldownMs = try container.decodeIfPresent(Int.self, forKey: .defaultEventCooldownMs) ?? 1_200
        self.requiredStableFrames = try container.decodeIfPresent(Int.self, forKey: .requiredStableFrames) ?? 4
    }
}

public struct DeskDaemonSettings: Codable, Equatable, Sendable {
    public var schemaVersion: Int
    public var captureEnabledOnLaunch: Bool
    public var gestureThresholds: GestureThresholds
    public var bindings: [ActionBinding]
    public var diagnosticsRetentionLimit: Int

    public init(
        schemaVersion: Int = 4,
        captureEnabledOnLaunch: Bool = false,
        gestureThresholds: GestureThresholds = GestureThresholds(),
        bindings: [ActionBinding] = DeskDaemonSettings.defaultBindings(),
        diagnosticsRetentionLimit: Int = 200
    ) {
        self.schemaVersion = schemaVersion
        self.captureEnabledOnLaunch = captureEnabledOnLaunch
        self.gestureThresholds = gestureThresholds
        self.bindings = bindings
        self.diagnosticsRetentionLimit = diagnosticsRetentionLimit
    }

    public static func defaultBindings() -> [ActionBinding] {
        GestureKind.allCases.map {
            ActionBinding(gestureKind: $0, isEnabled: false, action: .runNoOp)
        }
    }
}

public enum BindingValidationError: Error, Equatable, LocalizedError {
    case invalidCooldown(UUID)
    case invalidConfidence(UUID)
    case duplicateEnabledGesture(GestureKind)

    public var errorDescription: String? {
        switch self {
        case .invalidCooldown(let id): "Binding \(id) has an invalid cooldown."
        case .invalidConfidence(let id): "Binding \(id) has an invalid confidence threshold."
        case .duplicateEnabledGesture(let kind): "Multiple enabled bindings exist for \(kind.rawValue)."
        }
    }
}

public final class BindingValidator {
    public init() {}

    public func validate(_ bindings: [ActionBinding]) throws {
        var enabledGestures = Set<GestureKind>()
        for binding in bindings {
            guard binding.cooldownMs >= 0 else {
                throw BindingValidationError.invalidCooldown(binding.id)
            }
            guard (0...1).contains(binding.minimumConfidence) else {
                throw BindingValidationError.invalidConfidence(binding.id)
            }
            if binding.isEnabled {
                guard enabledGestures.insert(binding.gestureKind).inserted else {
                    throw BindingValidationError.duplicateEnabledGesture(binding.gestureKind)
                }
            }
        }
    }

    public func binding(for event: GestureEvent, in bindings: [ActionBinding]) -> ActionBinding? {
        bindings.first {
            $0.isEnabled &&
                $0.gestureKind == event.kind &&
                event.confidence >= $0.minimumConfidence
        }
    }
}

@MainActor
public final class BindingStore: ObservableObject {
    @Published public private(set) var settings: DeskDaemonSettings

    private let fileURL: URL
    private let validator: BindingValidator

    public init(fileURL: URL, validator: BindingValidator = BindingValidator()) {
        self.fileURL = fileURL
        self.validator = validator
        self.settings = Self.load(from: fileURL, validator: validator)
    }

    public static func defaultFileURL() throws -> URL {
        let base = try FileManager.default.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )
        let folder = base.appendingPathComponent("DeskDaemon", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appendingPathComponent("settings.json")
    }

    public func replace(_ settings: DeskDaemonSettings) throws {
        try validator.validate(settings.bindings)
        self.settings = settings
        try save()
    }

    public func updateBinding(_ binding: ActionBinding) throws {
        var next = settings
        if let index = next.bindings.firstIndex(where: { $0.id == binding.id }) {
            next.bindings[index] = binding
        } else {
            next.bindings.append(binding)
        }
        try replace(next)
    }

    public func resetToDefaults() throws {
        try replace(DeskDaemonSettings())
    }

    public func binding(for event: GestureEvent) -> ActionBinding? {
        validator.binding(for: event, in: settings.bindings)
    }

    public func save() throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(settings)
        try data.write(to: fileURL, options: .atomic)
    }

    private static func load(from fileURL: URL, validator: BindingValidator) -> DeskDaemonSettings {
        guard let data = try? Data(contentsOf: fileURL) else {
            return DeskDaemonSettings()
        }
        do {
            let decoded = try JSONDecoder().decode(DeskDaemonSettings.self, from: data)
            try validator.validate(decoded.bindings)
            guard decoded.schemaVersion <= 4 else {
                return DeskDaemonSettings()
            }
            return migrate(settingsWithCurrentDefaultBindings(decoded))
        } catch {
            let backup = fileURL.deletingLastPathComponent()
                .appendingPathComponent("settings.invalid-\(Int(Date().timeIntervalSince1970)).json")
            try? FileManager.default.copyItem(at: fileURL, to: backup)
            return DeskDaemonSettings()
        }
    }

    private static func settingsWithCurrentDefaultBindings(_ settings: DeskDaemonSettings) -> DeskDaemonSettings {
        var next = settings
        let existingKinds = Set(next.bindings.map(\.gestureKind))
        let missing = GestureKind.allCases
            .filter { !existingKinds.contains($0) }
            .map { ActionBinding(gestureKind: $0, isEnabled: false, action: .runNoOp) }
        next.bindings.append(contentsOf: missing)
        return next
    }

    private static func migrate(_ settings: DeskDaemonSettings) -> DeskDaemonSettings {
        var next = settings
        if next.schemaVersion < 2 {
            next.schemaVersion = 2
            next.gestureThresholds.minimumLandmarkConfidence = 0.45
            next.gestureThresholds.minimumGestureConfidence = 0.85
            next.gestureThresholds.requiredStableFrames = 4
            next.bindings = next.bindings.map { binding in
                var nextBinding = binding
                if nextBinding.minimumConfidence < 0.85 {
                    nextBinding.minimumConfidence = 0.85
                }
                nextBinding.action = migrateAction(nextBinding.action)
                return nextBinding
            }
        }
        if next.schemaVersion < 3 {
            next.schemaVersion = 3
            if next.gestureThresholds.swipeVelocity >= 1.0 {
                next.gestureThresholds.swipeVelocity = 0.75
            }
        }
        if next.schemaVersion < 4 {
            next.schemaVersion = 4
            if next.gestureThresholds.swipeVelocity >= 0.75 {
                next.gestureThresholds.swipeVelocity = 0.58
            }
        }
        if next.schemaVersion >= 2 {
            next.bindings = next.bindings.map { binding in
                var nextBinding = binding
                nextBinding.action = migrateAction(nextBinding.action)
                return nextBinding
            }
        }
        return next
    }

    private static func migrateAction(_ action: ActionDefinition) -> ActionDefinition {
        switch action {
        case .keyboardShortcut(let shortcut) where shortcut.key == .upArrow && shortcut.modifiers == [.control]:
            .systemAction(.missionControl)
        case .keyboardShortcut(let shortcut) where shortcut.key == .downArrow && shortcut.modifiers == [.control]:
            .systemAction(.appWindows)
        case .keyboardShortcut(let shortcut) where shortcut.key == .leftArrow && shortcut.modifiers == [.control]:
            .systemAction(.desktopLeft)
        case .keyboardShortcut(let shortcut) where shortcut.key == .rightArrow && shortcut.modifiers == [.control]:
            .systemAction(.desktopRight)
        case .keyboardShortcut(let shortcut) where shortcut.key == .space && shortcut.modifiers == [.command]:
            .systemAction(.spotlight)
        case .keyboardShortcut(let shortcut) where shortcut.key == .q && shortcut.modifiers == [.control, .command]:
            .systemAction(.lockScreen)
        case .keyboardShortcut(let shortcut) where shortcut.key == .five && shortcut.modifiers == [.shift, .command]:
            .systemAction(.screenshotToolbar)
        case .openApplication(let bundleIdentifier) where bundleIdentifier == "com.apple.finder":
            .systemAction(.showFinder)
        default:
            action
        }
    }
}
