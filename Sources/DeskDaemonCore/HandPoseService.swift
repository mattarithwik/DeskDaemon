@preconcurrency import AVFoundation
import CoreGraphics
import Foundation
@preconcurrency import Vision

public final class HandPoseService: @unchecked Sendable {
    public var onLandmarkFrame: (@Sendable (LandmarkFrame) -> Void)?
    public var onError: (@Sendable (ErrorSummary) -> Void)?

    private let queue = DispatchQueue(label: "DeskDaemon.HandPose")
    private let request: VNDetectHumanHandPoseRequest
    private var isProcessing = false
    private var minimumConfidence: Double

    public init(minimumConfidence: Double = 0.65) {
        self.minimumConfidence = minimumConfidence
        self.request = VNDetectHumanHandPoseRequest()
        self.request.maximumHandCount = 1
    }

    public func updateMinimumConfidence(_ minimumConfidence: Double) {
        queue.async {
            self.minimumConfidence = minimumConfidence
        }
    }

    public func process(_ sampleBuffer: CMSampleBuffer) {
        let buffer = UncheckedSampleBuffer(sampleBuffer)
        queue.async {
            guard !self.isProcessing else { return }
            self.isProcessing = true
            let started = Date()
            defer { self.isProcessing = false }

            let handler = VNImageRequestHandler(cmSampleBuffer: buffer.value, orientation: .up, options: [:])

            do {
                try handler.perform([self.request])
                guard let observation = self.request.results?.first else { return }
                let points = try self.landmarkPoints(from: observation)
                guard !points.isEmpty else { return }
                guard self.hasUsablePalmAnchor(points) else { return }
                let size = Self.frameSize(from: buffer.value)
                let frame = LandmarkFrame(
                    timestamp: Date(),
                    hand: .unknown,
                    landmarks: points,
                    frameSize: size,
                    sourceLatencyMs: Date().timeIntervalSince(started) * 1_000
                )
                self.onLandmarkFrame?(frame)
            } catch {
                self.onError?(ErrorSummary(title: "Hand pose detection failed", detail: error.localizedDescription))
            }
        }
    }

    public static func normalizedPoint(
        name: LandmarkName,
        location: CGPoint,
        confidence: Float,
        yOriginIsBottom: Bool = true
    ) -> LandmarkPoint {
        LandmarkPoint(
            name: name,
            x: min(1, max(0, Double(location.x))),
            y: min(1, max(0, Double(yOriginIsBottom ? location.y : 1 - location.y))),
            z: nil,
            confidence: Double(confidence)
        )
    }

    private func landmarkPoints(from observation: VNHumanHandPoseObservation) throws -> [LandmarkPoint] {
        let recognized = try observation.recognizedPoints(.all)
        return Self.jointMap.compactMap { jointName, landmarkName in
            guard let point = recognized[jointName] else { return nil }
            return Self.normalizedPoint(name: landmarkName, location: point.location, confidence: point.confidence)
        }
    }

    private func hasUsablePalmAnchor(_ points: [LandmarkPoint]) -> Bool {
        let anchorNames: Set<LandmarkName> = [.wrist, .indexMCP, .middleMCP, .ringMCP, .littleMCP]
        let anchors = points.filter { anchorNames.contains($0.name) }
        guard anchors.count >= 3 else { return false }
        let average = anchors.reduce(0) { $0 + $1.confidence } / Double(anchors.count)
        return average >= minimumConfidence
    }

    private static func frameSize(from sampleBuffer: CMSampleBuffer) -> CGSize {
        guard let imageBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return .zero }
        return CGSize(width: CVPixelBufferGetWidth(imageBuffer), height: CVPixelBufferGetHeight(imageBuffer))
    }

    private static let jointMap: [(VNHumanHandPoseObservation.JointName, LandmarkName)] = [
        (.wrist, .wrist),
        (.thumbCMC, .thumbCMC),
        (.thumbMP, .thumbMP),
        (.thumbIP, .thumbIP),
        (.thumbTip, .thumbTip),
        (.indexMCP, .indexMCP),
        (.indexPIP, .indexPIP),
        (.indexDIP, .indexDIP),
        (.indexTip, .indexTip),
        (.middleMCP, .middleMCP),
        (.middlePIP, .middlePIP),
        (.middleDIP, .middleDIP),
        (.middleTip, .middleTip),
        (.ringMCP, .ringMCP),
        (.ringPIP, .ringPIP),
        (.ringDIP, .ringDIP),
        (.ringTip, .ringTip),
        (.littleMCP, .littleMCP),
        (.littlePIP, .littlePIP),
        (.littleDIP, .littleDIP),
        (.littleTip, .littleTip)
    ]
}

private struct UncheckedSampleBuffer: @unchecked Sendable {
    let value: CMSampleBuffer

    init(_ value: CMSampleBuffer) {
        self.value = value
    }
}
