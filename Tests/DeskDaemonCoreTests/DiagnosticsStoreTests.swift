import CoreGraphics
import DeskDaemonCore
import XCTest

@MainActor
final class DiagnosticsStoreTests: XCTestCase {
    func testFrameRecordingUpdatesMetricsWithoutAddingEventLogEntries() {
        let store = DiagnosticsStore()
        let start = Date(timeIntervalSince1970: 1_000)

        store.recordFrame(timestamp: start, latencyMs: 12.25)
        store.recordFrame(timestamp: start.addingTimeInterval(0.1), latencyMs: 10.5)
        store.flushFrameMetrics()

        XCTAssertEqual(store.processedFrameCount, 2)
        XCTAssertEqual(store.latestDetectionLatencyMs, 10.5)
        XCTAssertNotNil(store.frameRate)
        XCTAssertTrue(store.events.isEmpty)
    }

    func testFrameMetricsAreThrottledBetweenFlushes() {
        let store = DiagnosticsStore()
        let start = Date(timeIntervalSince1970: 1_000)

        store.recordFrame(timestamp: start, latencyMs: 12)
        store.recordFrame(timestamp: start.addingTimeInterval(0.05), latencyMs: 11)
        store.recordFrame(timestamp: start.addingTimeInterval(0.10), latencyMs: 10)

        XCTAssertEqual(store.processedFrameCount, 1)

        store.recordFrame(timestamp: start.addingTimeInterval(0.30), latencyMs: 9)

        XCTAssertEqual(store.processedFrameCount, 4)
        XCTAssertEqual(store.latestDetectionLatencyMs, 9)
    }

    func testGestureRecordingIncludesDetailedContext() {
        let store = DiagnosticsStore()
        let event = GestureEvent(
            timestamp: Date(),
            kind: .pinch,
            confidence: 0.91,
            hand: .right,
            normalizedPosition: CGPoint(x: 0.4, y: 0.6),
            velocity: CGVector(dx: 1.2, dy: -0.5),
            metadata: ["source": "test"]
        )

        store.recordGesture(event)

        XCTAssertEqual(store.events.count, 1)
        XCTAssertEqual(store.latestGesture?.kind, .pinch)
        XCTAssertTrue(store.events[0].detail?.contains("confidence=0.910") == true)
        XCTAssertTrue(store.events[0].detail?.contains("hand=right") == true)
        XCTAssertTrue(store.events[0].detail?.contains("velocity=") == true)
        XCTAssertTrue(store.events[0].detail?.contains("metadata={source=test}") == true)
    }
}
