@preconcurrency import AVFoundation
import Combine
import Foundation

public final class CameraCaptureService: NSObject, ObservableObject, @unchecked Sendable {
    @Published public private(set) var state: CaptureState = .idle

    public var onFrame: (@Sendable (CMSampleBuffer) -> Void)?

    private let session = AVCaptureSession()
    private let captureQueue = DispatchQueue(label: "DeskDaemon.CameraCapture")
    private let sessionQueue = DispatchQueue(label: "DeskDaemon.CameraSession")
    private let videoOutput = AVCaptureVideoDataOutput()
    private var isConfigured = false

    public override init() {
        super.init()
    }

    public func start() {
        sessionQueue.async {
            Task { @MainActor in
                self.state = .requestingPermission
            }

            let status = AVCaptureDevice.authorizationStatus(for: .video)
            guard status == .authorized else {
                Task { @MainActor in
                    self.state = .failed(ErrorSummary(title: "Camera permission missing", detail: "Grant Camera access before starting capture."))
                }
                return
            }

            do {
                try self.configureIfNeeded()
                if !self.session.isRunning {
                    self.session.startRunning()
                }
                Task { @MainActor in
                    self.state = .running
                }
            } catch {
                Task { @MainActor in
                    self.state = .failed(ErrorSummary(title: "Camera start failed", detail: error.localizedDescription))
                }
            }
        }
    }

    public func stop() {
        sessionQueue.async {
            if self.session.isRunning {
                self.session.stopRunning()
            }
            Task { @MainActor in
                self.state = .stopped
            }
        }
    }

    public func restart() {
        stop()
        start()
    }

    private func configureIfNeeded() throws {
        guard !isConfigured else { return }
        session.beginConfiguration()
        defer { session.commitConfiguration() }

        session.sessionPreset = .medium

        guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .unspecified)
            ?? AVCaptureDevice.default(for: .video)
        else {
            throw CameraCaptureError.cameraUnavailable
        }
        configureFrameRate(for: device)

        let input = try AVCaptureDeviceInput(device: device)
        guard session.canAddInput(input) else {
            throw CameraCaptureError.inputUnavailable
        }
        session.addInput(input)

        videoOutput.alwaysDiscardsLateVideoFrames = true
        videoOutput.videoSettings = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
        ]
        videoOutput.setSampleBufferDelegate(self, queue: captureQueue)
        guard session.canAddOutput(videoOutput) else {
            throw CameraCaptureError.outputUnavailable
        }
        session.addOutput(videoOutput)

        if let connection = videoOutput.connection(with: .video), connection.isVideoMirroringSupported {
            connection.automaticallyAdjustsVideoMirroring = false
            connection.isVideoMirrored = true
        }

        isConfigured = true
    }

    private func configureFrameRate(for device: AVCaptureDevice) {
        do {
            try device.lockForConfiguration()
            defer { device.unlockForConfiguration() }
            let frameDuration = CMTime(value: 1, timescale: 15)
            if device.activeFormat.videoSupportedFrameRateRanges.contains(where: { $0.minFrameRate <= 15 && 15 <= $0.maxFrameRate }) {
                device.activeVideoMinFrameDuration = frameDuration
                device.activeVideoMaxFrameDuration = frameDuration
            }
        } catch {
            NSLog("DeskDaemon could not configure camera frame rate: \(error.localizedDescription)")
        }
    }
}

extension CameraCaptureService: AVCaptureVideoDataOutputSampleBufferDelegate {
    public func captureOutput(
        _ output: AVCaptureOutput,
        didOutput sampleBuffer: CMSampleBuffer,
        from connection: AVCaptureConnection
    ) {
        onFrame?(sampleBuffer)
    }
}

public enum CameraCaptureError: Error, LocalizedError {
    case cameraUnavailable
    case inputUnavailable
    case outputUnavailable

    public var errorDescription: String? {
        switch self {
        case .cameraUnavailable: "No video camera is available."
        case .inputUnavailable: "The camera input could not be added."
        case .outputUnavailable: "The video output could not be added."
        }
    }
}
