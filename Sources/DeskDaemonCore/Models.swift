import CoreGraphics
import Foundation

public enum LandmarkName: String, Codable, CaseIterable, Sendable {
    case wrist
    case thumbCMC
    case thumbMP
    case thumbIP
    case thumbTip
    case indexMCP
    case indexPIP
    case indexDIP
    case indexTip
    case middleMCP
    case middlePIP
    case middleDIP
    case middleTip
    case ringMCP
    case ringPIP
    case ringDIP
    case ringTip
    case littleMCP
    case littlePIP
    case littleDIP
    case littleTip
}

public enum Handedness: String, Codable, CaseIterable, Sendable {
    case left
    case right
    case unknown
}

public enum GestureKind: String, Codable, CaseIterable, Sendable, Identifiable {
    case openPalm
    case closedFist
    case pinch
    case swipeLeft
    case swipeRight
    case swipeUp
    case swipeDown
    case hold
    case point
    case peaceSign
    case threeFinger
    case fourFinger
    case thumbsUp
    case thumbsDown
    case fingerGun
    case okSign
    case rockSign
    case shaka

    public var id: String { rawValue }
}

public enum MediaKeyKind: String, Codable, CaseIterable, Sendable {
    case playPause
    case next
    case previous
    case volumeUp
    case volumeDown
    case mute
}

public enum SystemActionKind: String, Codable, CaseIterable, Sendable {
    case missionControl
    case appWindows
    case desktopLeft
    case desktopRight
    case windowLeftHalf
    case windowRightHalf
    case spotlight
    case lockScreen
    case screenshotToolbar
    case showFinder
}

public enum ModifierKey: String, Codable, CaseIterable, Sendable {
    case command
    case option
    case control
    case shift
}

public enum KeyboardKey: String, Codable, CaseIterable, Sendable {
    case a
    case b
    case c
    case d
    case e
    case f
    case g
    case h
    case i
    case j
    case k
    case l
    case m
    case n
    case o
    case p
    case q
    case r
    case s
    case t
    case u
    case v
    case w
    case x
    case y
    case z
    case zero
    case one
    case two
    case three
    case four
    case five
    case six
    case seven
    case eight
    case nine
    case leftArrow
    case rightArrow
    case upArrow
    case downArrow
    case escape
    case space
    case returnKey
    case tab
}

public struct KeyboardShortcutDefinition: Codable, Equatable, Sendable {
    public var key: KeyboardKey
    public var modifiers: Set<ModifierKey>

    public init(key: KeyboardKey, modifiers: Set<ModifierKey> = []) {
        self.key = key
        self.modifiers = modifiers
    }
}

public enum ActionDefinition: Codable, Equatable, Sendable {
    case keyboardShortcut(KeyboardShortcutDefinition)
    case mediaKey(MediaKeyKind)
    case mediaKeyPress(MediaKeyKind, count: Int)
    case systemAction(SystemActionKind)
    case openApplication(bundleIdentifier: String)
    case runNoOp
}

public struct LandmarkPoint: Codable, Equatable, Sendable {
    public let name: LandmarkName
    public let x: Double
    public let y: Double
    public let z: Double?
    public let confidence: Double

    public init(name: LandmarkName, x: Double, y: Double, z: Double? = nil, confidence: Double) {
        self.name = name
        self.x = x
        self.y = y
        self.z = z
        self.confidence = confidence
    }
}

public struct LandmarkFrame: Codable, Equatable, Sendable {
    public let id: UUID
    public let timestamp: Date
    public let hand: Handedness?
    public let landmarks: [LandmarkPoint]
    public let frameSize: CGSize
    public let sourceLatencyMs: Double

    public init(
        id: UUID = UUID(),
        timestamp: Date,
        hand: Handedness? = nil,
        landmarks: [LandmarkPoint],
        frameSize: CGSize,
        sourceLatencyMs: Double = 0
    ) {
        self.id = id
        self.timestamp = timestamp
        self.hand = hand
        self.landmarks = landmarks
        self.frameSize = frameSize
        self.sourceLatencyMs = sourceLatencyMs
    }

    public func point(_ name: LandmarkName) -> LandmarkPoint? {
        landmarks.first { $0.name == name }
    }
}

public struct GestureEvent: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public let timestamp: Date
    public let kind: GestureKind
    public let confidence: Double
    public let hand: Handedness?
    public let normalizedPosition: CGPoint?
    public let velocity: CGVector?
    public let metadata: [String: String]

    public init(
        id: UUID = UUID(),
        timestamp: Date,
        kind: GestureKind,
        confidence: Double,
        hand: Handedness? = nil,
        normalizedPosition: CGPoint? = nil,
        velocity: CGVector? = nil,
        metadata: [String: String] = [:]
    ) {
        self.id = id
        self.timestamp = timestamp
        self.kind = kind
        self.confidence = confidence
        self.hand = hand
        self.normalizedPosition = normalizedPosition
        self.velocity = velocity
        self.metadata = metadata
    }
}

public struct ActionBinding: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public var gestureKind: GestureKind
    public var isEnabled: Bool
    public var action: ActionDefinition
    public var cooldownMs: Int
    public var minimumConfidence: Double

    public init(
        id: UUID = UUID(),
        gestureKind: GestureKind,
        isEnabled: Bool,
        action: ActionDefinition,
        cooldownMs: Int = 1_200,
        minimumConfidence: Double = 0.85
    ) {
        self.id = id
        self.gestureKind = gestureKind
        self.isEnabled = isEnabled
        self.action = action
        self.cooldownMs = cooldownMs
        self.minimumConfidence = minimumConfidence
    }
}

public struct ErrorSummary: Codable, Equatable, Sendable {
    public let title: String
    public let detail: String

    public init(title: String, detail: String) {
        self.title = title
        self.detail = detail
    }
}

public enum CaptureState: Equatable, Sendable {
    case idle
    case requestingPermission
    case running
    case stopped
    case failed(ErrorSummary)

    public var label: String {
        switch self {
        case .idle: "Idle"
        case .requestingPermission: "Requesting Camera"
        case .running: "Running"
        case .stopped: "Stopped"
        case .failed(let summary): "Failed: \(summary.title)"
        }
    }
}
