import AVFoundation
import CoreMedia
import CoreVideo
import Foundation
import QuartzCore

public struct CameraInfo: Hashable, Sendable {
    public var id: String
    public var name: String
    public var kind: String
}

/// What the active camera is delivering.
public struct CameraProfile: Equatable, Sendable {
    public var id: String
    public var name: String
    public var kind: String
    public var width: Int
    public var height: Int
    public var fps: Double

    public var summary: String { "\(name) (\(kind)) — \(width)×\(height) @ \(Int(fps.rounded())) fps" }
}

/// macOS video effects that alter the frames Fyngarin analyses.
public enum VideoEffectWarning: String, CaseIterable, Sendable {
    case reactions, portrait, studioLight, backgroundReplacement

    public var message: String {
        switch self {
        case .reactions: return "Gesture Reactions are on: thumbs-up or peace signs can add effects to the camera image."
        case .portrait: return "Portrait effect is on: background blur can hide parts of your hand."
        case .studioLight: return "Studio Light is on: it can change how your hand looks in the image."
        case .backgroundReplacement: return "Background replacement is on: it can cut out parts of your hand."
        }
    }
}

public enum CameraError: Error, LocalizedError {
    case notAuthorized
    case noCamera
    case cannotAddInput
    case cannotAddOutput

    public var errorDescription: String? {
        switch self {
        case .notAuthorized: return "Camera access was not granted."
        case .noCamera: return "No camera found."
        case .cannotAddInput: return "Could not open the camera."
        case .cannotAddOutput: return "Could not read frames from the camera."
        }
    }
}

/// Captures frames from the built-in camera, an iPhone (Continuity Camera) or a USB camera.
public final class CameraManager: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    public let session = AVCaptureSession()
    public let queue = DispatchQueue(label: "fyngarin.capture", qos: .userInteractive)
    /// Called on `queue` with the frame, its presentation time and the arrival time (host clock).
    public var onFrame: ((CVPixelBuffer, Double, Double) -> Void)?
    public private(set) var currentDevice: AVCaptureDevice?
    public private(set) var profile: CameraProfile?
    /// Called on the main queue when the capture session stops with an error (camera taken, unplugged…).
    public var onRuntimeError: ((Error) -> Void)?
    /// Target frame rate: 30 balances latency and battery; 60 for the lowest latency.
    public var preferredFrameRate: Double = 30

    private let output = AVCaptureVideoDataOutput()
    private var lastPointOfInterestUpdate: Double = 0
    private var runtimeObserver: NSObjectProtocol?

    public override init() {
        super.init()
        runtimeObserver = NotificationCenter.default.addObserver(
            forName: AVCaptureSession.runtimeErrorNotification, object: session, queue: .main
        ) { [weak self] note in
            let error = note.userInfo?[AVCaptureSessionErrorKey] as? Error ?? CameraError.cannotAddInput
            Log.capture.error("Capture runtime error: \(error.localizedDescription, privacy: .public)")
            self?.onRuntimeError?(error)
        }
    }

    deinit {
        if let runtimeObserver { NotificationCenter.default.removeObserver(runtimeObserver) }
    }

    /// Turns off Center Stage (it crops and pans, which breaks the hand→screen mapping).
    public static func configureVideoEffects() {
        if AVCaptureDevice.centerStageControlMode != .app {
            AVCaptureDevice.centerStageControlMode = .app
        }
        if AVCaptureDevice.isCenterStageEnabled {
            AVCaptureDevice.isCenterStageEnabled = false
        }
    }

    /// Effects the user has on for this app that change the camera image.
    public static func videoEffectWarnings() -> [VideoEffectWarning] {
        var warnings: [VideoEffectWarning] = []
        if AVCaptureDevice.reactionEffectGesturesEnabled { warnings.append(.reactions) }
        if AVCaptureDevice.isPortraitEffectEnabled { warnings.append(.portrait) }
        if AVCaptureDevice.isStudioLightEnabled { warnings.append(.studioLight) }
        if AVCaptureDevice.isBackgroundReplacementEnabled { warnings.append(.backgroundReplacement) }
        return warnings
    }

    /// Opens the system Video Effects panel so the user can turn effects off.
    public static func showVideoEffectsSettings() {
        AVCaptureDevice.showSystemUserInterface(.videoEffects)
    }

    private static func kind(of device: AVCaptureDevice) -> String {
        switch device.deviceType {
        case .builtInWideAngleCamera: return "Built-in"
        case .continuityCamera: return "iPhone"
        default: return "USB"
        }
    }

    private static var deviceTypes: [AVCaptureDevice.DeviceType] {
        [.builtInWideAngleCamera, .continuityCamera, .external]
    }

    public static func devices() -> [AVCaptureDevice] {
        AVCaptureDevice.DiscoverySession(deviceTypes: deviceTypes, mediaType: .video, position: .unspecified).devices
    }

    public static func availableCameras() -> [CameraInfo] {
        devices().map { CameraInfo(id: $0.uniqueID, name: $0.localizedName, kind: kind(of: $0)) }
    }

    public static func requestAccess(_ completion: @escaping (Bool) -> Void) {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: completion(true)
        case .notDetermined: AVCaptureDevice.requestAccess(for: .video) { completion($0) }
        default: completion(false)
        }
    }

    /// Starts capture from `cameraID` (or the default camera). Safe to call again to switch cameras.
    public func start(cameraID: String?) throws {
        guard AVCaptureDevice.authorizationStatus(for: .video) == .authorized else { throw CameraError.notAuthorized }
        let all = Self.devices()
        guard
            let device = all.first(where: { $0.uniqueID == cameraID })
                ?? all.first(where: { $0.deviceType == .builtInWideAngleCamera })
                ?? all.first
        else { throw CameraError.noCamera }

        Self.configureVideoEffects()
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        session.inputs.forEach { session.removeInput($0) }

        let input = try AVCaptureDeviceInput(device: device)
        guard session.canAddInput(input) else { throw CameraError.cannotAddInput }
        session.addInput(input)
        configureFormat(device)

        if session.outputs.isEmpty {
            output.alwaysDiscardsLateVideoFrames = true
            output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange]
            output.setSampleBufferDelegate(self, queue: queue)
            guard session.canAddOutput(output) else { throw CameraError.cannotAddOutput }
            session.addOutput(output)
        }
        currentDevice = device
        let dims = CMVideoFormatDescriptionGetDimensions(device.activeFormat.formatDescription)
        let duration = device.activeVideoMinFrameDuration
        let fps = duration.seconds > 0 ? 1 / duration.seconds : preferredFrameRate
        profile = CameraProfile(
            id: device.uniqueID, name: device.localizedName, kind: Self.kind(of: device),
            width: Int(dims.width), height: Int(dims.height), fps: fps)
        Log.capture.info("Camera: \(self.profile?.summary ?? "?", privacy: .public)")
        if !session.isRunning {
            queue.async { [session] in session.startRunning() }
        }
    }

    public func stop() {
        queue.async { [session] in
            if session.isRunning { session.stopRunning() }
        }
    }

    public var isRunning: Bool { session.isRunning }

    /// Picks ~720p at the preferred frame rate (or the closest the camera supports).
    private func configureFormat(_ device: AVCaptureDevice) {
        var best: (format: AVCaptureDevice.Format, score: Double, fps: Double)?
        for format in device.formats {
            let dims = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
            guard dims.width >= 640 else { continue }
            let maxFPS = format.videoSupportedFrameRateRanges.map(\.maxFrameRate).max() ?? 0
            let fps = min(maxFPS, preferredFrameRate)
            let sizePenalty = abs(Double(dims.width) - 1280) / 1280
            let score = fps / preferredFrameRate * 2 - sizePenalty
            if best == nil || score > best!.score { best = (format, score, fps) }
        }
        guard let best, (try? device.lockForConfiguration()) != nil else { return }
        device.activeFormat = best.format
        if let range = best.format.videoSupportedFrameRateRanges.first(where: { $0.maxFrameRate >= best.fps }) {
            let duration = CMTime(value: 1, timescale: CMTimeScale(best.fps.rounded()))
            if duration >= range.minFrameDuration && duration <= range.maxFrameDuration {
                device.activeVideoMinFrameDuration = duration
                device.activeVideoMaxFrameDuration = duration
            }
        }
        if device.isExposureModeSupported(.continuousAutoExposure) {
            device.exposureMode = .continuousAutoExposure
        }
        device.unlockForConfiguration()
    }

    /// Meters exposure on the hand (helps when backlit). `point` is in un-mirrored camera space.
    public func meterExposure(at point: Point2?) {
        guard let device = currentDevice, device.isExposurePointOfInterestSupported else { return }
        let now = CACurrentMediaTime()
        // Throttle hand-following updates; a reset to center (nil) always goes through.
        guard point == nil || now - lastPointOfInterestUpdate > 0.5 else { return }
        lastPointOfInterestUpdate = now
        guard (try? device.lockForConfiguration()) != nil else { return }
        device.exposurePointOfInterest = point.map { CGPoint(x: $0.x, y: $0.y) } ?? CGPoint(x: 0.5, y: 0.5)
        if device.isExposureModeSupported(.continuousAutoExposure) {
            device.exposureMode = .continuousAutoExposure
        }
        device.unlockForConfiguration()
    }

    public func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard let buffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        let pts = CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(sampleBuffer))
        onFrame?(buffer, pts, CACurrentMediaTime())
    }
}
