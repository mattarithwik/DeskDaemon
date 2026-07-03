import CoreGraphics
import Foundation

public struct GestureEngineConfiguration: Equatable, Sendable {
    public var thresholds: GestureThresholds
    public var historyWindowMs: Int

    public init(thresholds: GestureThresholds = GestureThresholds(), historyWindowMs: Int = 500) {
        self.thresholds = thresholds
        self.historyWindowMs = historyWindowMs
    }
}

public final class GestureEngine {
    private var configuration: GestureEngineConfiguration
    private var history: [LandmarkFrame] = []
    private var rawHistory: [LandmarkFrame] = []
    private var smoothedPoints: [LandmarkName: LandmarkPoint] = [:]
    private var candidateStarts: [GestureKind: Date] = [:]
    private var candidateFrameCounts: [GestureKind: Int] = [:]
    private var lastEmission: [GestureKind: Date] = [:]

    private static let swipeKinds: Set<GestureKind> = [.swipeLeft, .swipeRight, .swipeUp, .swipeDown]
    private static let staticKinds: Set<GestureKind> = [
        .pinch,
        .hold,
        .openPalm,
        .closedFist,
        .point,
        .peaceSign,
        .threeFinger,
        .fourFinger,
        .thumbsUp,
        .thumbsDown,
        .fingerGun,
        .okSign,
        .rockSign,
        .shaka
    ]

    public init(configuration: GestureEngineConfiguration = GestureEngineConfiguration()) {
        self.configuration = configuration
    }

    public func update(configuration: GestureEngineConfiguration) {
        self.configuration = configuration
    }

    public func reset() {
        history.removeAll()
        rawHistory.removeAll()
        smoothedPoints.removeAll()
        candidateStarts.removeAll()
        candidateFrameCounts.removeAll()
        lastEmission.removeAll()
    }

    public func process(_ frame: LandmarkFrame) -> [GestureEvent] {
        guard palmAnchorConfidence(frame) >= configuration.thresholds.minimumLandmarkConfidence else {
            return []
        }

        appendRawHistory(frame)
        let smoothedFrame = smooth(frame)
        appendHistory(smoothedFrame)

        var emitted: [GestureEvent] = []
        let now = frame.timestamp
        let palm = palmCenter(in: smoothedFrame)

        if let event = recognizeSwipe(in: frame, now: now) {
            emitted.append(event)
            resetCandidates(Array(Self.staticKinds))
            return emitted
        }

        if let event = recognizeBestStaticPose(in: smoothedFrame, palm: palm, now: now) {
            emitted.append(event)
        }

        return emitted
    }

    private func appendHistory(_ frame: LandmarkFrame) {
        history.append(frame)
        let window = Double(configuration.historyWindowMs) / 1_000
        history.removeAll { frame.timestamp.timeIntervalSince($0.timestamp) > window }
    }

    private func appendRawHistory(_ frame: LandmarkFrame) {
        rawHistory.append(frame)
        rawHistory.removeAll { frame.timestamp.timeIntervalSince($0.timestamp) > 0.60 }
    }

    private func smooth(_ frame: LandmarkFrame) -> LandmarkFrame {
        let velocity = palmVelocity(including: frame)
        let alpha = min(0.85, max(0.15, abs(velocity.dx) > 0.8 || abs(velocity.dy) > 0.8 ? 0.75 : 0.25))
        let points = frame.landmarks.map { point in
            guard let previous = smoothedPoints[point.name] else {
                smoothedPoints[point.name] = point
                return point
            }
            let smoothed = LandmarkPoint(
                name: point.name,
                x: alpha * point.x + (1 - alpha) * previous.x,
                y: alpha * point.y + (1 - alpha) * previous.y,
                z: point.z,
                confidence: point.confidence
            )
            smoothedPoints[point.name] = smoothed
            return smoothed
        }
        return LandmarkFrame(
            id: frame.id,
            timestamp: frame.timestamp,
            hand: frame.hand,
            landmarks: points,
            frameSize: frame.frameSize,
            sourceLatencyMs: frame.sourceLatencyMs
        )
    }

    private func recognizeSwipe(in frame: LandmarkFrame, now: Date) -> GestureEvent? {
        guard let palm = palmCenter(in: frame) else { return nil }
        let samples = rawHistory
            .filter { sample in
                let age = now.timeIntervalSince(sample.timestamp)
                return age >= 0.06 && age <= 0.50
            }
            .compactMap { sample -> (LandmarkFrame, CGPoint)? in
                guard let palm = palmCenter(in: sample) else { return nil }
                return (sample, palm)
            }
        guard let reference = samples.max(by: { abs(palm.x - $0.1.x) < abs(palm.x - $1.1.x) }) else {
            return nil
        }
        let elapsed = now.timeIntervalSince(reference.0.timestamp)
        guard elapsed > 0 else { return nil }
        let displacement = CGVector(dx: palm.x - reference.1.x, dy: palm.y - reference.1.y)
        let velocity = CGVector(dx: displacement.dx / elapsed, dy: displacement.dy / elapsed)
        let threshold = configuration.thresholds.swipeVelocity
        let minimumDisplacement = 0.075

        let dominantHorizontal = abs(displacement.dx) >= abs(displacement.dy) * 1.18
        let dominantVertical = abs(displacement.dy) >= abs(displacement.dx) * 1.18
        let consistentHorizontal = directionConsistency(axis: .horizontal, expectedSign: displacement.dx.sign, now: now) >= 0.60
        let consistentVertical = directionConsistency(axis: .vertical, expectedSign: displacement.dy.sign, now: now) >= 0.60

        if dominantHorizontal && consistentHorizontal && displacement.dx <= -minimumDisplacement && velocity.dx <= -threshold {
            return emit(kind: .swipeLeft, confidence: swipeConfidence(velocity: abs(velocity.dx), displacement: abs(displacement.dx), threshold: threshold), frame: frame, position: palm, velocity: velocity)
        }
        if dominantHorizontal && consistentHorizontal && displacement.dx >= minimumDisplacement && velocity.dx >= threshold {
            return emit(kind: .swipeRight, confidence: swipeConfidence(velocity: abs(velocity.dx), displacement: abs(displacement.dx), threshold: threshold), frame: frame, position: palm, velocity: velocity)
        }
        if dominantVertical && consistentVertical && displacement.dy >= minimumDisplacement && velocity.dy >= threshold {
            return emit(kind: .swipeUp, confidence: swipeConfidence(velocity: abs(velocity.dy), displacement: abs(displacement.dy), threshold: threshold), frame: frame, position: palm, velocity: velocity)
        }
        if dominantVertical && consistentVertical && displacement.dy <= -minimumDisplacement && velocity.dy <= -threshold {
            return emit(kind: .swipeDown, confidence: swipeConfidence(velocity: abs(velocity.dy), displacement: abs(displacement.dy), threshold: threshold), frame: frame, position: palm, velocity: velocity)
        }
        resetCandidates(Array(Self.swipeKinds))
        return nil
    }

    private enum SwipeAxis {
        case horizontal
        case vertical
    }

    private func directionConsistency(axis: SwipeAxis, expectedSign: FloatingPointSign, now: Date) -> Double {
        let palms = rawHistory
            .filter { now.timeIntervalSince($0.timestamp) <= 0.50 }
            .compactMap { palmCenter(in: $0) }
        guard palms.count >= 3 else { return 1 }
        let matches = zip(palms, palms.dropFirst()).filter { previous, next in
            let delta: Double
            switch axis {
            case .horizontal:
                delta = next.x - previous.x
            case .vertical:
                delta = next.y - previous.y
            }
            guard abs(delta) >= 0.006 else { return true }
            return delta.sign == expectedSign
        }.count
        return Double(matches) / Double(max(1, palms.count - 1))
    }

    private func swipeConfidence(velocity: Double, displacement: Double, threshold: Double) -> Double {
        let velocityScore = min(1, velocity / max(0.001, threshold * 1.45))
        let distanceScore = min(1, displacement / 0.16)
        return max(0.82, min(1, velocityScore * 0.70 + distanceScore * 0.30))
    }

    private func recognizeBestStaticPose(in frame: LandmarkFrame, palm: CGPoint?, now: Date) -> GestureEvent? {
        guard let candidate = bestStaticPoseCandidate(in: frame) else {
            resetCandidates(Array(Self.staticKinds))
            return nil
        }

        resetCandidates(Array(Self.staticKinds.subtracting([candidate.kind])))
        guard candidate.confidence >= configuration.thresholds.minimumGestureConfidence else {
            clearCandidate(candidate.kind)
            return nil
        }

        let start = candidateStarts[candidate.kind] ?? now
        candidateStarts[candidate.kind] = start
        candidateFrameCounts[candidate.kind, default: 0] += 1
        guard now.timeIntervalSince(start) * 1_000 >= Double(candidate.requiredMs) else {
            return nil
        }
        guard candidateFrameCounts[candidate.kind, default: 0] >= max(1, configuration.thresholds.requiredStableFrames) else {
            return nil
        }
        return emit(
            kind: candidate.kind,
            confidence: candidate.confidence,
            frame: frame,
            position: palm,
            velocity: nil
        )
    }

    private struct StaticPoseCandidate {
        let kind: GestureKind
        let confidence: Double
        let requiredMs: Int
        let priority: Int
    }

    private func bestStaticPoseCandidate(in frame: LandmarkFrame) -> StaticPoseCandidate? {
        var candidates: [StaticPoseCandidate] = []
        let holdMs = configuration.thresholds.holdDurationMs

        if let pinch = pinchScore(in: frame), pinch >= 0.8 {
            candidates.append(StaticPoseCandidate(kind: .pinch, confidence: pinch, requiredMs: 150, priority: 102))
        }
        if okSignScore(in: frame) >= 0.8 {
            candidates.append(StaticPoseCandidate(kind: .okSign, confidence: okSignScore(in: frame), requiredMs: 180, priority: 110))
        }
        if fingerGunScore(in: frame) >= 0.8 {
            candidates.append(StaticPoseCandidate(kind: .fingerGun, confidence: fingerGunScore(in: frame), requiredMs: holdMs, priority: 105))
        }
        if rockSignScore(in: frame) >= 0.8 {
            candidates.append(StaticPoseCandidate(kind: .rockSign, confidence: rockSignScore(in: frame), requiredMs: holdMs, priority: 100))
        }
        if shakaScore(in: frame) >= 0.8 {
            candidates.append(StaticPoseCandidate(kind: .shaka, confidence: shakaScore(in: frame), requiredMs: holdMs, priority: 98))
        }
        if thumbPoseScore(in: frame, direction: .up) >= 0.95 {
            candidates.append(StaticPoseCandidate(kind: .thumbsUp, confidence: thumbPoseScore(in: frame, direction: .up), requiredMs: holdMs, priority: 95))
        }
        if thumbPoseScore(in: frame, direction: .down) >= 0.95 {
            candidates.append(StaticPoseCandidate(kind: .thumbsDown, confidence: thumbPoseScore(in: frame, direction: .down), requiredMs: holdMs, priority: 95))
        }
        if fourFingerScore(in: frame) >= 0.95 {
            candidates.append(StaticPoseCandidate(kind: .fourFinger, confidence: fourFingerScore(in: frame), requiredMs: holdMs, priority: 86))
        }
        if threeFingerScore(in: frame) >= 0.8 {
            candidates.append(StaticPoseCandidate(kind: .threeFinger, confidence: threeFingerScore(in: frame), requiredMs: holdMs, priority: 84))
        }
        if peaceSignScore(in: frame) >= 0.8 {
            candidates.append(StaticPoseCandidate(kind: .peaceSign, confidence: peaceSignScore(in: frame), requiredMs: holdMs, priority: 82))
        }
        if pointScore(in: frame) >= 0.8 {
            candidates.append(StaticPoseCandidate(kind: .point, confidence: pointScore(in: frame), requiredMs: holdMs, priority: 80))
        }
        if fistScore(in: frame) >= 0.75 {
            candidates.append(StaticPoseCandidate(kind: .closedFist, confidence: fistScore(in: frame), requiredMs: holdMs, priority: 75))
        }
        if fingerExtensionScore(in: frame) >= 0.8 {
            candidates.append(StaticPoseCandidate(kind: .openPalm, confidence: fingerExtensionScore(in: frame), requiredMs: holdMs, priority: 72))
        }

        if let best = candidates.sorted(by: poseSort).first {
            return best
        }
        let hold = stableHandScore()
        guard hold >= 0.8 else { return nil }
        return StaticPoseCandidate(kind: .hold, confidence: hold, requiredMs: holdMs, priority: 10)
    }

    private func poseSort(_ lhs: StaticPoseCandidate, _ rhs: StaticPoseCandidate) -> Bool {
        if lhs.priority != rhs.priority {
            return lhs.priority > rhs.priority
        }
        return lhs.confidence > rhs.confidence
    }

    private func emit(
        kind: GestureKind,
        confidence: Double,
        frame: LandmarkFrame,
        position: CGPoint?,
        velocity: CGVector?
    ) -> GestureEvent? {
        if let previous = lastEmission[kind] {
            let elapsedMs = frame.timestamp.timeIntervalSince(previous) * 1_000
            guard elapsedMs >= Double(configuration.thresholds.defaultEventCooldownMs) else {
                return nil
            }
        }
        lastEmission[kind] = frame.timestamp
        return GestureEvent(
            timestamp: frame.timestamp,
            kind: kind,
            confidence: confidence,
            hand: frame.hand,
            normalizedPosition: position,
            velocity: velocity
        )
    }

    private func clearCandidate(_ kind: GestureKind) {
        candidateStarts.removeValue(forKey: kind)
        candidateFrameCounts.removeValue(forKey: kind)
    }

    private func resetCandidates(_ kinds: [GestureKind]) {
        kinds.forEach { candidateStarts.removeValue(forKey: $0) }
    }

    private func averageConfidence(_ frame: LandmarkFrame) -> Double {
        guard !frame.landmarks.isEmpty else { return 0 }
        return frame.landmarks.reduce(0) { $0 + $1.confidence } / Double(frame.landmarks.count)
    }

    private func palmAnchorConfidence(_ frame: LandmarkFrame) -> Double {
        let names: Set<LandmarkName> = [.wrist, .indexMCP, .middleMCP, .ringMCP, .littleMCP]
        let points = frame.landmarks.filter { names.contains($0.name) }
        guard !points.isEmpty else { return 0 }
        return points.reduce(0) { $0 + $1.confidence } / Double(points.count)
    }

    private func palmCenter(in frame: LandmarkFrame) -> CGPoint? {
        let names: [LandmarkName] = [.wrist, .indexMCP, .middleMCP, .ringMCP, .littleMCP]
        let points = names.compactMap { point($0, in: frame) }
        guard !points.isEmpty else { return nil }
        let x = points.reduce(0) { $0 + $1.x } / Double(points.count)
        let y = points.reduce(0) { $0 + $1.y } / Double(points.count)
        return CGPoint(x: x, y: y)
    }

    private func palmScale(in frame: LandmarkFrame) -> Double {
        guard let wrist = point(.wrist, in: frame), let middleMCP = point(.middleMCP, in: frame) else {
            return 1
        }
        return max(0.1, distance(wrist, middleMCP) * 2.5)
    }

    private func distance(_ first: LandmarkName, _ second: LandmarkName, in frame: LandmarkFrame) -> Double? {
        guard let a = point(first, in: frame), let b = point(second, in: frame) else { return nil }
        return distance(a, b)
    }

    private func distance(_ a: LandmarkPoint, _ b: LandmarkPoint) -> Double {
        let dx = a.x - b.x
        let dy = a.y - b.y
        let dz = (a.z ?? 0) - (b.z ?? 0)
        return (dx * dx + dy * dy + dz * dz).squareRoot()
    }

    private func fingerExtensionScore(in frame: LandmarkFrame) -> Double {
        let fingers: [(LandmarkName, LandmarkName)] = [
            (.thumbTip, .thumbIP),
            (.indexTip, .indexPIP),
            (.middleTip, .middlePIP),
            (.ringTip, .ringPIP),
            (.littleTip, .littlePIP)
        ]
        let extended = fingers.filter { tip, joint in
            guard let tip = point(tip, in: frame), let joint = point(joint, in: frame) else { return false }
            return tip.y > joint.y + 0.035
        }
        return Double(extended.count) / Double(fingers.count)
    }

    private func pinchScore(in frame: LandmarkFrame) -> Double? {
        guard let distance = distance(.thumbTip, .indexTip, in: frame) else { return nil }
        let threshold = configuration.thresholds.pinchDistance * palmScale(in: frame)
        guard distance <= threshold else { return nil }
        return min(1, 1 - distance / max(threshold, 0.001) + 0.35)
    }

    private func pointScore(in frame: LandmarkFrame) -> Double {
        score(
            extended: [.indexTip],
            folded: [.middleTip, .ringTip, .littleTip],
            in: frame
        )
    }

    private func peaceSignScore(in frame: LandmarkFrame) -> Double {
        score(
            extended: [.indexTip, .middleTip],
            folded: [.ringTip, .littleTip],
            in: frame
        )
    }

    private func threeFingerScore(in frame: LandmarkFrame) -> Double {
        score(
            extended: [.indexTip, .middleTip, .ringTip],
            folded: [.littleTip],
            in: frame
        )
    }

    private func fourFingerScore(in frame: LandmarkFrame) -> Double {
        score(
            extended: [.indexTip, .middleTip, .ringTip, .littleTip],
            folded: [.thumbTip],
            in: frame
        )
    }

    private func fingerGunScore(in frame: LandmarkFrame) -> Double {
        let fingerScore = score(
            extended: [.indexTip],
            folded: [.middleTip, .ringTip, .littleTip],
            in: frame
        )
        let thumbScore = sideThumbScore(in: frame)
        guard thumbScore >= 1 else { return 0 }
        return (fingerScore * 4 + thumbScore) / 5
    }

    private func okSignScore(in frame: LandmarkFrame) -> Double {
        guard let pinch = pinchScore(in: frame) else { return 0 }
        let extended = extensionScore([.middleTip, .ringTip, .littleTip], in: frame)
        return (pinch * 2 + extended * 3) / 5
    }

    private func rockSignScore(in frame: LandmarkFrame) -> Double {
        score(
            extended: [.indexTip, .littleTip],
            folded: [.middleTip, .ringTip],
            in: frame
        )
    }

    private func shakaScore(in frame: LandmarkFrame) -> Double {
        let fingers = score(
            extended: [.littleTip],
            folded: [.indexTip, .middleTip, .ringTip],
            in: frame
        )
        let thumb = sideThumbScore(in: frame)
        guard thumb >= 1 else { return 0 }
        return (fingers * 4 + thumb) / 5
    }

    private enum ThumbDirection {
        case up
        case down
    }

    private func thumbPoseScore(in frame: LandmarkFrame, direction: ThumbDirection) -> Double {
        guard let thumbTip = point(.thumbTip, in: frame), let thumbIP = point(.thumbIP, in: frame) else { return 0 }
        let thumbExtended: Bool
        switch direction {
        case .up:
            thumbExtended = thumbTip.y > thumbIP.y + 0.06
        case .down:
            thumbExtended = thumbTip.y < thumbIP.y - 0.06
        }
        let folded = foldedScore([.indexTip, .middleTip, .ringTip, .littleTip], in: frame)
        return ((thumbExtended ? 1.0 : 0.0) + folded * 4) / 5
    }

    private func sideThumbScore(in frame: LandmarkFrame) -> Double {
        guard let thumbTip = point(.thumbTip, in: frame),
              let thumbIP = point(.thumbIP, in: frame),
              let wrist = point(.wrist, in: frame)
        else { return 0 }
        let horizontal = abs(thumbTip.x - thumbIP.x) > 0.055
        let awayFromPalm = abs(thumbTip.x - wrist.x) > abs(thumbIP.x - wrist.x)
        return horizontal && awayFromPalm ? 1 : 0
    }

    private func score(extended: [LandmarkName], folded: [LandmarkName], in frame: LandmarkFrame) -> Double {
        let extendedScore = extensionScore(extended, in: frame)
        let foldedScore = foldedScore(folded, in: frame)
        let total = Double(extended.count + folded.count)
        guard total > 0 else { return 0 }
        return (extendedScore * Double(extended.count) + foldedScore * Double(folded.count)) / total
    }

    private func extensionScore(_ tips: [LandmarkName], in frame: LandmarkFrame) -> Double {
        guard !tips.isEmpty else { return 1 }
        let extended = tips.filter { tipName in
            guard let jointName = proximalJoint(for: tipName),
                  let tip = point(tipName, in: frame),
                  let joint = point(jointName, in: frame)
            else { return false }
            return tip.y > joint.y + 0.035
        }
        return Double(extended.count) / Double(tips.count)
    }

    private func foldedScore(_ tips: [LandmarkName], in frame: LandmarkFrame) -> Double {
        guard !tips.isEmpty else { return 1 }
        guard let palm = palmCenter(in: frame) else { return 0 }
        let scale = palmScale(in: frame)
        let folded = tips.filter { name in
            guard let tip = point(name, in: frame) else { return false }
            let dx = tip.x - palm.x
            let dy = tip.y - palm.y
            return (dx * dx + dy * dy).squareRoot() <= 0.24 * scale
        }
        return Double(folded.count) / Double(tips.count)
    }

    private func proximalJoint(for tip: LandmarkName) -> LandmarkName? {
        switch tip {
        case .thumbTip: .thumbIP
        case .indexTip: .indexPIP
        case .middleTip: .middlePIP
        case .ringTip: .ringPIP
        case .littleTip: .littlePIP
        default: nil
        }
    }

    private func fistScore(in frame: LandmarkFrame) -> Double {
        guard let palm = palmCenter(in: frame) else { return 0 }
        let tips: [LandmarkName] = [.thumbTip, .indexTip, .middleTip, .ringTip, .littleTip]
        let scale = palmScale(in: frame)
        let folded = tips.filter { name in
            guard let tip = point(name, in: frame) else { return false }
            let dx = tip.x - palm.x
            let dy = tip.y - palm.y
            return (dx * dx + dy * dy).squareRoot() <= 0.22 * scale
        }
        return Double(folded.count) / Double(tips.count)
    }

    private func stableHandScore() -> Double {
        guard history.count >= 2, let first = history.first, let last = history.last else { return 0 }
        guard last.timestamp.timeIntervalSince(first.timestamp) * 1_000 >= Double(configuration.thresholds.holdDurationMs) else {
            return 0
        }
        guard let firstPalm = palmCenter(in: first), let lastPalm = palmCenter(in: last) else { return 0 }
        let dx = lastPalm.x - firstPalm.x
        let dy = lastPalm.y - firstPalm.y
        let movement = (dx * dx + dy * dy).squareRoot()
        return max(0, min(1, 1 - movement / 0.08))
    }

    private func palmVelocity(including frame: LandmarkFrame) -> CGVector {
        guard let old = history.last, let oldPalm = palmCenter(in: old), let newPalm = palmCenter(in: frame) else {
            return .zero
        }
        let elapsed = frame.timestamp.timeIntervalSince(old.timestamp)
        guard elapsed > 0 else { return .zero }
        return CGVector(dx: (newPalm.x - oldPalm.x) / elapsed, dy: (newPalm.y - oldPalm.y) / elapsed)
    }

    private func point(_ name: LandmarkName, in frame: LandmarkFrame) -> LandmarkPoint? {
        guard let point = frame.point(name),
              point.confidence >= configuration.thresholds.minimumLandmarkConfidence
        else {
            return nil
        }
        return point
    }
}
