import AVFoundation
import Photos
import UIKit

/// Records video from the iPhone's main camera with settings the stock gimbal app does not offer:
/// 25p/50p, HLG 10-bit, a chosen bitrate, and locked exposure and white balance.
final class CameraManager: NSObject, ObservableObject, AVCaptureFileOutputRecordingDelegate {
    enum Resolution: String, CaseIterable, Identifiable {
        case uhd = "4K"
        case hd = "1080p"
        var id: String { rawValue }
        var width: Int32 { self == .uhd ? 3840 : 1920 }
        var height: Int32 { self == .uhd ? 2160 : 1080 }
    }

    static let frameRates = [25, 30, 50, 60]
    /// 0 means "let the iPhone decide".
    static let bitrates = [0, 30, 60, 100]

    @Published var resolution: Resolution = .uhd
    @Published var fps = 25
    @Published var hlg = false
    @Published var bitrateMbps = 60
    @Published var exposureLocked = false
    @Published var whiteBalanceLocked = false

    @Published var isRecording = false
    @Published var recordingStarted: Date?
    @Published var status = "Starting camera…"
    @Published var formatSummary = ""

    let session: AVCaptureSession
    let previewLayer: AVCaptureVideoPreviewLayer

    private let queue = DispatchQueue(label: "samsaracam.camera")
    private let movieOutput = AVCaptureMovieFileOutput()
    private var device: AVCaptureDevice?
    private var configured = false
    private var rotationCoordinator: AVCaptureDevice.RotationCoordinator?
    private var rotationObservation: NSKeyValueObservation?

    override init() {
        let captureSession = AVCaptureSession()
        let layer = AVCaptureVideoPreviewLayer(session: captureSession)
        layer.videoGravity = .resizeAspect
        session = captureSession
        previewLayer = layer
        super.init()
    }

    // MARK: - Setup

    func start() {
        guard !configured else { return }
        configured = true
        let resolution = self.resolution
        let fps = self.fps
        let hlg = self.hlg
        AVCaptureDevice.requestAccess(for: .video) { [weak self] videoOK in
            AVCaptureDevice.requestAccess(for: .audio) { _ in
                guard let self else { return }
                guard videoOK else {
                    self.report("Camera access is off. Allow it in Settings → SamsaraCam.")
                    return
                }
                self.queue.async {
                    self.configureSession()
                    self.applyFormatOnQueue(resolution: resolution, fps: fps, hlg: hlg)
                    self.session.startRunning()
                }
            }
        }
    }

    private func configureSession() {
        session.beginConfiguration()
        session.automaticallyConfiguresCaptureDeviceForWideColor = false

        guard let camera = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back),
              let cameraInput = try? AVCaptureDeviceInput(device: camera),
              session.canAddInput(cameraInput) else {
            session.commitConfiguration()
            report("No rear camera available.")
            return
        }
        session.addInput(cameraInput)

        if let microphone = AVCaptureDevice.default(for: .audio),
           let microphoneInput = try? AVCaptureDeviceInput(device: microphone),
           session.canAddInput(microphoneInput) {
            session.addInput(microphoneInput)
        }

        if session.canAddOutput(movieOutput) {
            session.addOutput(movieOutput)
        }
        session.commitConfiguration()
        device = camera

        DispatchQueue.main.async {
            let coordinator = AVCaptureDevice.RotationCoordinator(device: camera, previewLayer: self.previewLayer)
            self.rotationCoordinator = coordinator
            self.rotationObservation = coordinator.observe(\.videoRotationAngleForHorizonLevelPreview, options: [.initial, .new]) { [weak self] coordinator, _ in
                let angle = coordinator.videoRotationAngleForHorizonLevelPreview
                DispatchQueue.main.async {
                    guard let connection = self?.previewLayer.connection else { return }
                    if connection.isVideoRotationAngleSupported(angle) {
                        connection.videoRotationAngle = angle
                    }
                }
            }
        }
    }

    // MARK: - Format (resolution, frame rate, colour)

    /// Call after changing resolution, fps or hlg.
    func applyFormat() {
        guard !isRecording else { return }
        let resolution = self.resolution
        let fps = self.fps
        let hlg = self.hlg
        let exposureLocked = self.exposureLocked
        let whiteBalanceLocked = self.whiteBalanceLocked
        queue.async {
            self.applyFormatOnQueue(resolution: resolution, fps: fps, hlg: hlg)
            self.applyLocksOnQueue(exposure: exposureLocked, whiteBalance: whiteBalanceLocked)
        }
    }

    private func applyFormatOnQueue(resolution: Resolution, fps: Int, hlg: Bool) {
        guard let camera = device else { return }
        let rate = Double(fps)

        let matches = camera.formats.filter { format in
            let size = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
            guard size.width == resolution.width, size.height == resolution.height else { return false }
            guard format.videoSupportedFrameRateRanges.contains(where: { $0.minFrameRate <= rate && rate <= $0.maxFrameRate }) else { return false }
            let pixelFormat = CMFormatDescriptionGetMediaSubType(format.formatDescription)
            if hlg {
                return pixelFormat == kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange
                    && format.supportedColorSpaces.contains(.HLG_BT2020)
            }
            return pixelFormat == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
                || pixelFormat == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange
        }

        // Prefer the format whose top frame rate is closest above the one we want.
        func topRate(_ format: AVCaptureDevice.Format) -> Double {
            format.videoSupportedFrameRateRanges.map { $0.maxFrameRate }.max() ?? 0
        }
        guard let chosen = matches.min(by: { topRate($0) < topRate($1) }) else {
            report("This iPhone cannot record \(resolution.rawValue) at \(fps) fps\(hlg ? " in HLG" : ""). Pick another setting.")
            return
        }

        do {
            try camera.lockForConfiguration()
        } catch {
            report("Could not change camera settings: \(error.localizedDescription)")
            return
        }
        session.beginConfiguration()
        camera.activeFormat = chosen
        let frameDuration = CMTime(value: 1, timescale: CMTimeScale(fps))
        camera.activeVideoMinFrameDuration = frameDuration
        camera.activeVideoMaxFrameDuration = frameDuration
        camera.activeColorSpace = hlg ? .HLG_BT2020 : .sRGB
        session.commitConfiguration()
        camera.unlockForConfiguration()

        let summary = "\(resolution.rawValue) · \(fps) fps · \(hlg ? "HLG 10-bit" : "SDR")"
        DispatchQueue.main.async {
            self.formatSummary = summary
            self.status = "Ready"
        }
    }

    // MARK: - Exposure and white balance locks

    func applyLocks() {
        let exposure = exposureLocked
        let whiteBalance = whiteBalanceLocked
        queue.async {
            self.applyLocksOnQueue(exposure: exposure, whiteBalance: whiteBalance)
        }
    }

    private func applyLocksOnQueue(exposure: Bool, whiteBalance: Bool) {
        guard let camera = device, (try? camera.lockForConfiguration()) != nil else { return }
        let exposureMode: AVCaptureDevice.ExposureMode = exposure ? .locked : .continuousAutoExposure
        if camera.isExposureModeSupported(exposureMode) {
            camera.exposureMode = exposureMode
        }
        let whiteBalanceMode: AVCaptureDevice.WhiteBalanceMode = whiteBalance ? .locked : .continuousAutoWhiteBalance
        if camera.isWhiteBalanceModeSupported(whiteBalanceMode) {
            camera.whiteBalanceMode = whiteBalanceMode
        }
        camera.unlockForConfiguration()
    }

    // MARK: - Recording

    func toggleRecording() {
        if isRecording {
            queue.async { self.movieOutput.stopRecording() }
            return
        }
        let angle = rotationCoordinator?.videoRotationAngleForHorizonLevelCapture ?? 0
        let megabits = bitrateMbps
        queue.async {
            guard self.session.isRunning, !self.movieOutput.isRecording,
                  let connection = self.movieOutput.connection(with: .video) else {
                self.report("Camera is not ready yet.")
                return
            }
            if connection.isVideoRotationAngleSupported(angle) {
                connection.videoRotationAngle = angle
            }
            // The gimbal steadies the shot; digital stabilisation would crop and can cause zoom pops.
            if connection.isVideoStabilizationSupported {
                connection.preferredVideoStabilizationMode = .off
            }
            if self.movieOutput.availableVideoCodecTypes.contains(.hevc) {
                var settings: [String: Any] = [AVVideoCodecKey: AVVideoCodecType.hevc]
                if megabits > 0, self.movieOutput.supportedOutputSettingsKeys(for: connection).contains(AVVideoCompressionPropertiesKey) {
                    settings[AVVideoCompressionPropertiesKey] = [AVVideoAverageBitRateKey: megabits * 1_000_000]
                }
                self.movieOutput.setOutputSettings(settings, for: connection)
            }
            let name = "SamsaraCam-\(Int(Date().timeIntervalSince1970)).mov"
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(name)
            self.movieOutput.startRecording(to: url, recordingDelegate: self)
        }
    }

    func fileOutput(_ output: AVCaptureFileOutput, didStartRecordingTo fileURL: URL, from connections: [AVCaptureConnection]) {
        DispatchQueue.main.async {
            self.isRecording = true
            self.recordingStarted = Date()
            self.status = "Recording"
        }
    }

    func fileOutput(_ output: AVCaptureFileOutput, didFinishRecordingTo outputFileURL: URL,
                    from connections: [AVCaptureConnection], error: Error?) {
        DispatchQueue.main.async {
            self.isRecording = false
            self.recordingStarted = nil
        }
        if let error = error as NSError? {
            let finished = (error.userInfo[AVErrorRecordingSuccessfullyFinishedKey] as? Bool) ?? false
            if !finished {
                report("Recording failed: \(error.localizedDescription)")
                return
            }
        }
        saveToPhotos(outputFileURL)
    }

    private func saveToPhotos(_ url: URL) {
        report("Saving…")
        PHPhotoLibrary.requestAuthorization(for: .addOnly) { [weak self] authorization in
            guard authorization == .authorized || authorization == .limited else {
                self?.report("Photos access is off, so the clip was not saved. Allow it in Settings → SamsaraCam.")
                return
            }
            PHPhotoLibrary.shared().performChanges({
                let request = PHAssetCreationRequest.forAsset()
                let options = PHAssetResourceCreationOptions()
                options.shouldMoveFile = true
                request.addResource(with: .video, fileURL: url, options: options)
            }, completionHandler: { success, error in
                if success {
                    self?.report("Saved to Photos")
                } else {
                    self?.report("Could not save: \(error?.localizedDescription ?? "unknown error")")
                }
            })
        }
    }

    private func report(_ text: String) {
        DispatchQueue.main.async { self.status = text }
    }
}
