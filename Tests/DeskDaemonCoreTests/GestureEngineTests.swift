import CoreGraphics
import DeskDaemonCore
import XCTest

final class GestureEngineTests: XCTestCase {
    func testPinchEmitsAfterMinimumDuration() {
        let engine = GestureEngine()
        let start = Date(timeIntervalSince1970: 1_000)

        XCTAssertTrue(engine.process(Self.pinchFrame(at: start)).isEmpty)
        let events = Self.eventsAfterStableFrames(engine: engine, start: start, frame: Self.pinchFrame)

        XCTAssertTrue(events.contains { $0.kind == .pinch })
    }

    func testStaticGestureRequiresConsecutiveStableFrames() {
        let engine = GestureEngine()
        let start = Date(timeIntervalSince1970: 1_000)

        XCTAssertTrue(engine.process(Self.peaceFrame(at: start)).isEmpty)
        XCTAssertTrue(engine.process(Self.peaceFrame(at: start.addingTimeInterval(0.16))).isEmpty)
        XCTAssertTrue(engine.process(Self.peaceFrame(at: start.addingTimeInterval(0.32))).isEmpty)

        let events = engine.process(Self.peaceFrame(at: start.addingTimeInterval(0.48)))
        XCTAssertTrue(events.contains { $0.kind == .peaceSign })
    }

    func testSwipeLeftEmitsAboveVelocityThreshold() {
        let engine = GestureEngine()
        let start = Date(timeIntervalSince1970: 1_000)

        _ = engine.process(Self.openPalmFrame(at: start, palmX: 0.68))
        _ = engine.process(Self.openPalmFrame(at: start.addingTimeInterval(0.08), palmX: 0.62))
        let events = engine.process(Self.openPalmFrame(at: start.addingTimeInterval(0.18), palmX: 0.50))

        XCTAssertTrue(events.contains { $0.kind == .swipeLeft })
    }

    func testSwipeRightEmitsAboveVelocityThreshold() {
        let engine = GestureEngine()
        let start = Date(timeIntervalSince1970: 1_000)

        _ = engine.process(Self.openPalmFrame(at: start, palmX: 0.32))
        _ = engine.process(Self.openPalmFrame(at: start.addingTimeInterval(0.08), palmX: 0.38))
        let events = engine.process(Self.openPalmFrame(at: start.addingTimeInterval(0.18), palmX: 0.50))

        XCTAssertTrue(events.contains { $0.kind == .swipeRight })
    }

    func testSwipeStillEmitsWhenFingerTipsBlurDuringMotion() {
        let engine = GestureEngine()
        let start = Date(timeIntervalSince1970: 1_000)

        var events: [GestureEvent] = []
        events.append(contentsOf: engine.process(Self.openPalmFrame(at: start, palmX: 0.30)))
        events.append(contentsOf: engine.process(Self.lowTipConfidenceFrame(Self.openPalmFrame(at: start.addingTimeInterval(0.08), palmX: 0.38))))
        events.append(contentsOf: engine.process(Self.lowTipConfidenceFrame(Self.openPalmFrame(at: start.addingTimeInterval(0.18), palmX: 0.48))))

        XCTAssertTrue(events.contains { $0.kind == .swipeRight })
    }

    func testDiagonalMovementDoesNotEmitHorizontalSwipe() {
        let engine = GestureEngine()
        let start = Date(timeIntervalSince1970: 1_000)

        _ = engine.process(Self.translatedFrame(Self.openPalmFrame(at: start), dx: -0.12, dy: -0.12))
        let events = engine.process(Self.translatedFrame(Self.openPalmFrame(at: start.addingTimeInterval(0.18)), dx: 0.06, dy: 0.06))

        XCTAssertFalse(events.contains { $0.kind == .swipeLeft || $0.kind == .swipeRight })
    }

    func testSwipeUpAndDownEmitAboveVelocityThreshold() {
        let start = Date(timeIntervalSince1970: 1_000)
        let configuration = GestureEngineConfiguration(
            thresholds: GestureThresholds(swipeVelocity: 0.6)
        )

        let upEngine = GestureEngine(configuration: configuration)
        _ = upEngine.process(Self.translatedFrame(Self.openPalmFrame(at: start), dy: -0.15))
        let upEvents = upEngine.process(Self.translatedFrame(Self.openPalmFrame(at: start.addingTimeInterval(0.3)), dy: 0.15))
        XCTAssertTrue(upEvents.contains { $0.kind == .swipeUp })

        let downEngine = GestureEngine(configuration: configuration)
        _ = downEngine.process(Self.translatedFrame(Self.openPalmFrame(at: start), dy: 0.15))
        let downEvents = downEngine.process(Self.translatedFrame(Self.openPalmFrame(at: start.addingTimeInterval(0.3)), dy: -0.15))
        XCTAssertTrue(downEvents.contains { $0.kind == .swipeDown })
    }

    func testCooldownPreventsRepeatedGestureEvents() {
        let engine = GestureEngine(configuration: GestureEngineConfiguration(
            thresholds: GestureThresholds(defaultEventCooldownMs: 1_200)
        ))
        let start = Date(timeIntervalSince1970: 1_000)

        let first = Self.eventsAfterStableFrames(engine: engine, start: start, frame: Self.pinchFrame)
        let second = engine.process(Self.pinchFrame(at: start.addingTimeInterval(0.4)))
        let third = engine.process(Self.pinchFrame(at: start.addingTimeInterval(1.8)))

        XCTAssertTrue(first.contains { $0.kind == .pinch })
        XCTAssertFalse(second.contains { $0.kind == .pinch })
        XCTAssertTrue(third.contains { $0.kind == .pinch })
    }

    func testLowConfidenceFrameDoesNotEmit() {
        let engine = GestureEngine()
        let events = engine.process(Self.openPalmFrame(at: Date(), confidence: 0.2))

        XCTAssertTrue(events.isEmpty)
    }

    func testAdditionalStaticGesturesEmit() {
        let start = Date(timeIntervalSince1970: 1_000)
        let frames: [((Date) -> LandmarkFrame, GestureKind)] = [
            (Self.pointFrame, .point),
            (Self.peaceFrame, .peaceSign),
            (Self.threeFingerFrame, .threeFinger),
            (Self.fourFingerFrame, .fourFinger),
            (Self.thumbsUpFrame, .thumbsUp),
            (Self.thumbsDownFrame, .thumbsDown),
            (Self.fingerGunFrame, .fingerGun),
            (Self.okSignFrame, .okSign),
            (Self.rockSignFrame, .rockSign),
            (Self.shakaFrame, .shaka)
        ]

        for (frame, kind) in frames {
            let engine = GestureEngine()
            XCTAssertTrue(engine.process(frame(start)).isEmpty)
            let events = Self.eventsAfterStableFrames(engine: engine, start: start, frame: frame)
            XCTAssertTrue(events.contains { $0.kind == kind }, "Expected \(kind), got \(events.map(\.kind))")
            XCTAssertEqual(events.filter { ![GestureKind.swipeLeft, .swipeRight, .swipeUp, .swipeDown].contains($0.kind) }.count, 1)
        }
    }

    func testSimilarGesturesResolveToMostSpecificPose() {
        let start = Date(timeIntervalSince1970: 1_000)

        let okEngine = GestureEngine()
        let okEvents = Self.eventsAfterStableFrames(engine: okEngine, start: start, frame: Self.okSignFrame)
        XCTAssertTrue(okEvents.contains { $0.kind == .okSign })
        XCTAssertFalse(okEvents.contains { $0.kind == .pinch })

        let fingerGunEngine = GestureEngine()
        let fingerGunEvents = Self.eventsAfterStableFrames(engine: fingerGunEngine, start: start, frame: Self.fingerGunFrame)
        XCTAssertTrue(fingerGunEvents.contains { $0.kind == .fingerGun })
        XCTAssertFalse(fingerGunEvents.contains { $0.kind == .point })

        let shakaEngine = GestureEngine()
        let shakaEvents = Self.eventsAfterStableFrames(engine: shakaEngine, start: start, frame: Self.shakaFrame)
        XCTAssertTrue(shakaEvents.contains { $0.kind == .shaka })
        XCTAssertFalse(shakaEvents.contains { $0.kind == .thumbsUp })
    }

    static func openPalmFrame(at date: Date, palmX: Double = 0.5, confidence: Double = 0.95) -> LandmarkFrame {
        let points: [LandmarkPoint] = [
            .init(name: .wrist, x: palmX, y: 0.20, confidence: confidence),
            .init(name: .thumbCMC, x: palmX - 0.16, y: 0.34, confidence: confidence),
            .init(name: .thumbMP, x: palmX - 0.19, y: 0.45, confidence: confidence),
            .init(name: .thumbIP, x: palmX - 0.22, y: 0.55, confidence: confidence),
            .init(name: .thumbTip, x: palmX - 0.26, y: 0.65, confidence: confidence),
            .init(name: .indexMCP, x: palmX - 0.08, y: 0.43, confidence: confidence),
            .init(name: .indexPIP, x: palmX - 0.10, y: 0.58, confidence: confidence),
            .init(name: .indexDIP, x: palmX - 0.10, y: 0.70, confidence: confidence),
            .init(name: .indexTip, x: palmX - 0.10, y: 0.82, confidence: confidence),
            .init(name: .middleMCP, x: palmX, y: 0.45, confidence: confidence),
            .init(name: .middlePIP, x: palmX, y: 0.62, confidence: confidence),
            .init(name: .middleDIP, x: palmX, y: 0.76, confidence: confidence),
            .init(name: .middleTip, x: palmX, y: 0.90, confidence: confidence),
            .init(name: .ringMCP, x: palmX + 0.08, y: 0.43, confidence: confidence),
            .init(name: .ringPIP, x: palmX + 0.10, y: 0.58, confidence: confidence),
            .init(name: .ringDIP, x: palmX + 0.10, y: 0.70, confidence: confidence),
            .init(name: .ringTip, x: palmX + 0.10, y: 0.82, confidence: confidence),
            .init(name: .littleMCP, x: palmX + 0.15, y: 0.39, confidence: confidence),
            .init(name: .littlePIP, x: palmX + 0.17, y: 0.51, confidence: confidence),
            .init(name: .littleDIP, x: palmX + 0.18, y: 0.62, confidence: confidence),
            .init(name: .littleTip, x: palmX + 0.19, y: 0.73, confidence: confidence)
        ]
        return LandmarkFrame(timestamp: date, hand: .right, landmarks: points, frameSize: CGSize(width: 640, height: 480))
    }

    static func pinchFrame(at date: Date) -> LandmarkFrame {
        var frame = foldedPoseFrame(at: date, extendedTips: [])
        let points = frame.landmarks.map { point in
            switch point.name {
            case .thumbTip:
                LandmarkPoint(name: point.name, x: 0.49, y: 0.42, confidence: point.confidence)
            case .indexTip:
                LandmarkPoint(name: point.name, x: 0.51, y: 0.42, confidence: point.confidence)
            default:
                point
            }
        }
        frame = LandmarkFrame(timestamp: date, hand: .right, landmarks: points, frameSize: frame.frameSize)
        return frame
    }

    static func pointFrame(at date: Date) -> LandmarkFrame {
        foldedPoseFrame(at: date, extendedTips: [.indexTip])
    }

    static func peaceFrame(at date: Date) -> LandmarkFrame {
        foldedPoseFrame(at: date, extendedTips: [.indexTip, .middleTip])
    }

    static func threeFingerFrame(at date: Date) -> LandmarkFrame {
        foldedPoseFrame(at: date, extendedTips: [.indexTip, .middleTip, .ringTip])
    }

    static func fourFingerFrame(at date: Date) -> LandmarkFrame {
        foldedPoseFrame(at: date, extendedTips: [.indexTip, .middleTip, .ringTip, .littleTip])
    }

    static func thumbsUpFrame(at date: Date) -> LandmarkFrame {
        var frame = foldedPoseFrame(at: date, extendedTips: [])
        let points = frame.landmarks.map { point in
            switch point.name {
            case .thumbIP:
                LandmarkPoint(name: point.name, x: 0.36, y: 0.50, confidence: point.confidence)
            case .thumbTip:
                LandmarkPoint(name: point.name, x: 0.35, y: 0.72, confidence: point.confidence)
            default:
                point
            }
        }
        frame = LandmarkFrame(timestamp: date, hand: .right, landmarks: points, frameSize: frame.frameSize)
        return frame
    }

    static func thumbsDownFrame(at date: Date) -> LandmarkFrame {
        var frame = foldedPoseFrame(at: date, extendedTips: [])
        let points = frame.landmarks.map { point in
            switch point.name {
            case .thumbIP:
                LandmarkPoint(name: point.name, x: 0.36, y: 0.50, confidence: point.confidence)
            case .thumbTip:
                LandmarkPoint(name: point.name, x: 0.35, y: 0.28, confidence: point.confidence)
            default:
                point
            }
        }
        frame = LandmarkFrame(timestamp: date, hand: .right, landmarks: points, frameSize: frame.frameSize)
        return frame
    }

    static func fingerGunFrame(at date: Date) -> LandmarkFrame {
        poseWithSideThumb(at: date, extendedTips: [.indexTip])
    }

    static func okSignFrame(at date: Date) -> LandmarkFrame {
        let frame = foldedPoseFrame(at: date, extendedTips: [.middleTip, .ringTip, .littleTip])
        let points = frame.landmarks.map { point in
            switch point.name {
            case .thumbTip:
                LandmarkPoint(name: point.name, x: 0.49, y: 0.72, confidence: point.confidence)
            case .indexTip:
                LandmarkPoint(name: point.name, x: 0.51, y: 0.72, confidence: point.confidence)
            default:
                point
            }
        }
        return LandmarkFrame(timestamp: date, hand: .right, landmarks: points, frameSize: frame.frameSize)
    }

    static func rockSignFrame(at date: Date) -> LandmarkFrame {
        foldedPoseFrame(at: date, extendedTips: [.indexTip, .littleTip])
    }

    static func shakaFrame(at date: Date) -> LandmarkFrame {
        poseWithSideThumb(at: date, extendedTips: [.littleTip])
    }

    static func translatedFrame(_ frame: LandmarkFrame, dx: Double = 0, dy: Double = 0) -> LandmarkFrame {
        LandmarkFrame(
            timestamp: frame.timestamp,
            hand: frame.hand,
            landmarks: frame.landmarks.map {
                LandmarkPoint(name: $0.name, x: $0.x + dx, y: $0.y + dy, z: $0.z, confidence: $0.confidence)
            },
            frameSize: frame.frameSize
        )
    }

    static func lowTipConfidenceFrame(_ frame: LandmarkFrame) -> LandmarkFrame {
        let tipNames: Set<LandmarkName> = [.thumbTip, .indexTip, .middleTip, .ringTip, .littleTip]
        return LandmarkFrame(
            timestamp: frame.timestamp,
            hand: frame.hand,
            landmarks: frame.landmarks.map {
                LandmarkPoint(name: $0.name, x: $0.x, y: $0.y, z: $0.z, confidence: tipNames.contains($0.name) ? 0.15 : $0.confidence)
            },
            frameSize: frame.frameSize
        )
    }

    private static func eventsAfterStableFrames(
        engine: GestureEngine,
        start: Date,
        frame: (Date) -> LandmarkFrame,
        count: Int = 4,
        interval: TimeInterval = 0.16
    ) -> [GestureEvent] {
        var events: [GestureEvent] = []
        for index in 0..<count {
            events.append(contentsOf: engine.process(frame(start.addingTimeInterval(Double(index) * interval))))
        }
        return events
    }

    private static func foldedPoseFrame(at date: Date, extendedTips: Set<LandmarkName>) -> LandmarkFrame {
        let base = openPalmFrame(at: date)
        let foldedLocations: [LandmarkName: (Double, Double)] = [
            .thumbTip: (0.43, 0.40),
            .indexTip: (0.46, 0.39),
            .middleTip: (0.50, 0.39),
            .ringTip: (0.54, 0.39),
            .littleTip: (0.58, 0.38)
        ]
        let points = base.landmarks.map { point in
            guard !extendedTips.contains(point.name), let location = foldedLocations[point.name] else {
                return point
            }
            return LandmarkPoint(name: point.name, x: location.0, y: location.1, confidence: point.confidence)
        }
        return LandmarkFrame(timestamp: date, hand: .right, landmarks: points, frameSize: base.frameSize)
    }

    private static func poseWithSideThumb(at date: Date, extendedTips: Set<LandmarkName>) -> LandmarkFrame {
        let frame = foldedPoseFrame(at: date, extendedTips: extendedTips)
        let points = frame.landmarks.map { point in
            switch point.name {
            case .thumbIP:
                LandmarkPoint(name: point.name, x: 0.36, y: 0.46, confidence: point.confidence)
            case .thumbTip:
                LandmarkPoint(name: point.name, x: 0.24, y: 0.48, confidence: point.confidence)
            default:
                point
            }
        }
        return LandmarkFrame(timestamp: date, hand: .right, landmarks: points, frameSize: frame.frameSize)
    }
}
