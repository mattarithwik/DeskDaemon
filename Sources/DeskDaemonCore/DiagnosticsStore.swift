import Foundation

public enum DiagnosticsEventKind: String, Codable, CaseIterable, Sendable {
    case frame
    case gesture
    case action
    case permission
    case error
    case settings
}

public struct DiagnosticsEvent: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public let timestamp: Date
    public let kind: DiagnosticsEventKind
    public let message: String
    public let detail: String?

    public init(
        id: UUID = UUID(),
        timestamp: Date = Date(),
        kind: DiagnosticsEventKind,
        message: String,
        detail: String? = nil
    ) {
        self.id = id
        self.timestamp = timestamp
        self.kind = kind
        self.message = message
        self.detail = detail
    }
}

public struct DiagnosticsSnapshot: Equatable, Sendable {
    public let events: [DiagnosticsEvent]
    public let frameRate: Double?
    public let latestDetectionLatencyMs: Double?
    public let processedFrameCount: Int
    public let latestGesture: GestureEvent?
    public let latestActionMessage: String?

    public init(
        events: [DiagnosticsEvent],
        frameRate: Double?,
        latestDetectionLatencyMs: Double?,
        processedFrameCount: Int,
        latestGesture: GestureEvent?,
        latestActionMessage: String?
    ) {
        self.events = events
        self.frameRate = frameRate
        self.latestDetectionLatencyMs = latestDetectionLatencyMs
        self.processedFrameCount = processedFrameCount
        self.latestGesture = latestGesture
        self.latestActionMessage = latestActionMessage
    }
}

@MainActor
public final class DiagnosticsStore: ObservableObject {
    @Published public private(set) var events: [DiagnosticsEvent] = []
    @Published public private(set) var frameRate: Double?
    @Published public private(set) var latestDetectionLatencyMs: Double?
    @Published public private(set) var processedFrameCount: Int = 0
    @Published public private(set) var latestGesture: GestureEvent?
    @Published public private(set) var latestActionMessage: String?

    private var frameTimestamps: [Date] = []
    private var totalProcessedFrameCount: Int = 0
    private var pendingFrameRate: Double?
    private var pendingDetectionLatencyMs: Double?
    private var lastMetricPublish: Date?
    private let retentionLimit: Int
    private let metricPublishInterval: TimeInterval = 0.25

    public init(retentionLimit: Int = 200) {
        self.retentionLimit = max(20, retentionLimit)
    }

    public func record(_ event: DiagnosticsEvent) {
        events.insert(event, at: 0)
        if events.count > retentionLimit {
            events.removeLast(events.count - retentionLimit)
        }
    }

    public func recordFrame(timestamp: Date = Date(), latencyMs: Double? = nil) {
        totalProcessedFrameCount += 1
        frameTimestamps.append(timestamp)
        frameTimestamps.removeAll { timestamp.timeIntervalSince($0) > 2 }
        if frameTimestamps.count > 1 {
            let interval = frameTimestamps.last!.timeIntervalSince(frameTimestamps.first!)
            pendingFrameRate = interval > 0 ? Double(frameTimestamps.count - 1) / interval : nil
        }
        if let latencyMs {
            pendingDetectionLatencyMs = latencyMs
        }
        publishFrameMetricsIfNeeded(timestamp: timestamp)
    }

    public func flushFrameMetrics() {
        publishFrameMetrics(force: true, timestamp: Date())
    }

    private func publishFrameMetricsIfNeeded(timestamp: Date) {
        guard lastMetricPublish == nil || timestamp.timeIntervalSince(lastMetricPublish!) >= metricPublishInterval else {
            return
        }
        publishFrameMetrics(force: false, timestamp: timestamp)
    }

    private func publishFrameMetrics(force: Bool, timestamp: Date) {
        guard force || processedFrameCount != totalProcessedFrameCount || frameRate != pendingFrameRate || latestDetectionLatencyMs != pendingDetectionLatencyMs else {
            return
        }
        processedFrameCount = totalProcessedFrameCount
        frameRate = pendingFrameRate
        latestDetectionLatencyMs = pendingDetectionLatencyMs
        lastMetricPublish = timestamp
    }

    public func recordGesture(_ gesture: GestureEvent) {
        latestGesture = gesture
        record(DiagnosticsEvent(
            kind: .gesture,
            message: "Gesture recognized: \(gesture.kind.rawValue)",
            detail: gestureDetail(gesture)
        ))
    }

    public func recordAction(_ message: String, detail: String? = nil, event: GestureEvent? = nil) {
        latestActionMessage = message
        let combinedDetail = [detail, event.map(gestureDetail)]
            .compactMap { $0 }
            .filter { !$0.isEmpty }
            .joined(separator: "\n")
        record(DiagnosticsEvent(kind: .action, message: message, detail: combinedDetail.isEmpty ? nil : combinedDetail))
    }

    public func recordPermission(_ message: String, detail: String? = nil) {
        record(DiagnosticsEvent(kind: .permission, message: message, detail: detail))
    }

    public func recordError(_ summary: ErrorSummary) {
        record(DiagnosticsEvent(kind: .error, message: summary.title, detail: summary.detail))
    }

    public func snapshot() -> DiagnosticsSnapshot {
        DiagnosticsSnapshot(
            events: events,
            frameRate: frameRate,
            latestDetectionLatencyMs: latestDetectionLatencyMs,
            processedFrameCount: processedFrameCount,
            latestGesture: latestGesture,
            latestActionMessage: latestActionMessage
        )
    }

    private func gestureDetail(_ gesture: GestureEvent) -> String {
        var parts = [
            "confidence=\(format(gesture.confidence))",
            "hand=\(gesture.hand?.rawValue ?? "unknown")"
        ]
        if let position = gesture.normalizedPosition {
            parts.append("position=(x:\(format(position.x)), y:\(format(position.y)))")
        }
        if let velocity = gesture.velocity {
            parts.append("velocity=(dx:\(format(velocity.dx)), dy:\(format(velocity.dy)))")
        }
        if !gesture.metadata.isEmpty {
            let metadata = gesture.metadata
                .sorted { $0.key < $1.key }
                .map { "\($0.key)=\($0.value)" }
                .joined(separator: ", ")
            parts.append("metadata={\(metadata)}")
        }
        return parts.joined(separator: " | ")
    }

    private func format(_ value: Double) -> String {
        String(format: "%.3f", value)
    }
}
