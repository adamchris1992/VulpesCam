import AVFoundation
import Combine
import Foundation
import Photos
import UIKit

/// Core AVFoundation sensor engine for VulpesCam.
/// Implements preview-first Deferred Start (<300ms cold-start target),
/// explicit physical lens switching with Macro Lock, full manual exposure/WB/focus,
/// HEIF/JPEG/ProRAW 12&48MP photo capture, and 4K HEVC/ProRes video recording.
@MainActor
final class CameraEngine: NSObject, ObservableObject {
    // MARK: - Published State

    @Published var selectedLens: LensOption = .wide24
    @Published var macroLockEnabled: Bool = true
    @Published var exposure: ExposureSettings = ExposureSettings()
    @Published var captureFormat: CaptureFormat = .heif
    @Published var mirrorToCustomAlbum: Bool = true

    @Published private(set) var isSessionRunning: Bool = false
    @Published private(set) var isRecordingVideo: Bool = false
    @Published private(set) var isBulbCapturing: Bool = false
    @Published private(set) var bulbElapsedSeconds: Double = 0.0
    @Published private(set) var coldStartDurationMs: Double?
    @Published private(set) var availableLenses: [LensOption] = LensOption.allCases
    @Published private(set) var supportsProRAW: Bool = false
    @Published private(set) var supports48MP: Bool = false
    @Published private(set) var supportsProRes: Bool = false
    @Published var statusMessage: String?
    @Published var errorMessage: String?

    // MARK: - Metal Viewfinder

    private(set) var viewfinderRenderer: MetalViewfinderRenderer?

    // MARK: - AVFoundation Pipeline

    private nonisolated(unsafe) let session = AVCaptureSession()
    private nonisolated let sessionQueue = DispatchQueue(label: "com.vulpescam.session", qos: .userInitiated)
    private nonisolated let videoOutputQueue = DispatchQueue(label: "com.vulpescam.videoOutput", qos: .userInteractive)

    private nonisolated(unsafe) var videoInput: AVCaptureDeviceInput?
    private nonisolated(unsafe) var audioInput: AVCaptureDeviceInput?
    private nonisolated(unsafe) let videoDataOutput = AVCaptureVideoDataOutput()
    private nonisolated(unsafe) let photoOutput = AVCapturePhotoOutput()
    private nonisolated(unsafe) let movieOutput = AVCaptureMovieFileOutput()

    private let photoLibraryService = PhotoLibraryService()
    private var startTimestamp: CFAbsoluteTime = 0
    private nonisolated(unsafe) var isConfigured = false
    private var bulbTimer: Timer?
    private var bulbStartTimestamp: CFAbsoluteTime = 0
    private var activePhotoDelegates: [Int64: PhotoCaptureCoordinator] = [:]

    override init() {
        super.init()
        self.viewfinderRenderer = MetalViewfinderRenderer { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, self.coldStartDurationMs == nil, self.startTimestamp > 0 else { return }
                self.coldStartDurationMs = (CFAbsoluteTimeGetCurrent() - self.startTimestamp) * 1000.0
            }
        }
    }

    // MARK: - Lifecycle & Cold-Start Pipeline

    func start() {
        startTimestamp = CFAbsoluteTimeGetCurrent()
        Task {
            let videoStatus = AVCaptureDevice.authorizationStatus(for: .video)
            if videoStatus == .notDetermined {
                let granted = await AVCaptureDevice.requestAccess(for: .video)
                guard granted else {
                    errorMessage = "Camera permission is required to use VulpesCam."
                    return
                }
            } else if videoStatus != .authorized {
                errorMessage = "Camera access denied. Enable it in Settings."
                return
            }

            configureAndStartSession()
        }
    }

    func stop() {
        sessionQueue.async { [weak self] in
            guard let self else { return }
            if self.session.isRunning {
                self.session.stopRunning()
            }
            Task { @MainActor [weak self] in
                self?.isSessionRunning = false
            }
        }
    }

    private func configureAndStartSession() {
        let initialLens = selectedLens
        let initialMacroLock = macroLockEnabled
        let initialFormat = captureFormat

        sessionQueue.async { [weak self] in
            guard let self else { return }

            if !self.isConfigured {
                self.session.beginConfiguration()
                self.session.sessionPreset = initialFormat.isVideo ? .hd4K3840x2160 : .photo

                // 1. Primary video input + preview-critical VideoDataOutput (Deferred Start = false)
                if let (device, zoom) = self.resolveDevice(for: initialLens, macroLock: initialMacroLock),
                   let input = try? AVCaptureDeviceInput(device: device),
                   self.session.canAddInput(input) {
                    self.session.addInput(input)
                    self.videoInput = input
                    self.applyZoom(zoom, to: device)
                }

                self.videoDataOutput.videoSettings = [
                    kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32BGRA)
                ]
                self.videoDataOutput.alwaysDiscardsLateVideoFrames = true
                self.videoDataOutput.setSampleBufferDelegate(self, queue: self.videoOutputQueue)
                if self.session.canAddOutput(self.videoDataOutput) {
                    self.session.addOutput(self.videoDataOutput)
                    DeferredStartHelper.configureDeferredStart(on: self.videoDataOutput, enabled: false)
                    self.configurePreviewConnection()
                }

                // 2. Secondary outputs with Deferred Start = true for <300ms cold start
                if self.session.canAddOutput(self.photoOutput) {
                    self.session.addOutput(self.photoOutput)
                    DeferredStartHelper.configureDeferredStart(on: self.photoOutput, enabled: true)
                    if self.photoOutput.isAppleProRAWSupported {
                        self.photoOutput.isAppleProRAWEnabled = true
                    }
                }

                if self.session.canAddOutput(self.movieOutput) {
                    self.session.addOutput(self.movieOutput)
                    DeferredStartHelper.configureDeferredStart(on: self.movieOutput, enabled: true)
                }

                self.session.commitConfiguration()
                self.isConfigured = true
                self.refreshCapabilities()
            }

            if !self.session.isRunning {
                self.session.startRunning()
                DeferredStartHelper.runDeferredStartIfNeeded(on: self.session)
            }

            Task { @MainActor [weak self] in
                self?.isSessionRunning = self?.session.isRunning ?? false
            }
        }
    }

    private nonisolated func configurePreviewConnection() {
        guard let connection = videoDataOutput.connection(with: .video) else { return }
        if connection.isVideoRotationAngleSupported(90) {
            connection.videoRotationAngle = 90
        }
    }

    private nonisolated func refreshCapabilities() {
        let proRAW = photoOutput.isAppleProRAWSupported
        let max48MP: Bool = {
            guard let device = videoInput?.device else { return false }
            return device.activeFormat.supportedMaxPhotoDimensions.contains {
                Int64($0.width) * Int64($0.height) >= 40_000_000
            }
        }()
        let proRes = movieOutput.availableVideoCodecTypes.contains(.proRes422)

        Task { @MainActor [weak self] in
            self?.supportsProRAW = proRAW
            self?.supports48MP = max48MP
            self?.supportsProRes = proRes
        }
    }

    // MARK: - Physical Lens Switching & Macro Lock

    func selectLens(_ lens: LensOption) {
        selectedLens = lens
        let macroLock = macroLockEnabled
        let currentExposure = exposure

        sessionQueue.async { [weak self] in
            guard let self, self.isConfigured else { return }
            guard let (targetDevice, zoomFactor) = self.resolveDevice(for: lens, macroLock: macroLock) else {
                Task { @MainActor [weak self] in
                    self?.errorMessage = "Lens \(lens.rawValue) (\(lens.focalLengthLabel)) unavailable on this device."
                }
                return
            }

            if self.videoInput?.device.uniqueID != targetDevice.uniqueID {
                self.session.beginConfiguration()
                if let existing = self.videoInput {
                    self.session.removeInput(existing)
                }
                if let newInput = try? AVCaptureDeviceInput(device: targetDevice),
                   self.session.canAddInput(newInput) {
                    self.session.addInput(newInput)
                    self.videoInput = newInput
                } else if let previous = self.videoInput, self.session.canAddInput(previous) {
                    self.session.addInput(previous)
                }
                self.configurePreviewConnection()
                self.session.commitConfiguration()
            }

            self.applyZoom(zoomFactor, to: targetDevice)
            self.applyExposureSettings(currentExposure, to: targetDevice)
            self.refreshCapabilities()
        }
    }

    func setMacroLock(_ enabled: Bool) {
        macroLockEnabled = enabled
        selectLens(selectedLens)
    }

    private nonisolated func resolveDevice(for lens: LensOption, macroLock: Bool) -> (AVCaptureDevice, CGFloat)? {
        if !macroLock && lens == .wide24 {
            if let triple = AVCaptureDevice.default(.builtInTripleCamera, for: .video, position: .back) {
                return (triple, 2.0) // 1x on triple virtual camera
            }
            if let dualWide = AVCaptureDevice.default(.builtInDualWideCamera, for: .video, position: .back) {
                return (dualWide, 2.0)
            }
        }

        if let physical = AVCaptureDevice.default(lens.physicalDeviceType, for: .video, position: .back) {
            return (physical, lens.deviceZoomFactor)
        }

        // Graceful fallback to main wide camera if device lacks ultra-wide or 5x telephoto
        if let wide = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back) {
            return (wide, lens.wideFallbackZoomFactor)
        }
        return nil
    }

    private nonisolated func applyZoom(_ zoomFactor: CGFloat, to device: AVCaptureDevice) {
        do {
            try device.lockForConfiguration()
            let maxZoom = min(device.activeFormat.videoMaxZoomFactor, 15.0)
            device.videoZoomFactor = min(max(zoomFactor, device.minAvailableVideoZoomFactor), maxZoom)
            device.unlockForConfiguration()
        } catch {
            // Ignore configuration lock failure on transient state
        }
    }

    // MARK: - Manual Exposure, White Balance & Focus

    func updateExposure(_ newExposure: ExposureSettings) {
        var clamped = newExposure
        clamped.clampAll()
        exposure = clamped

        sessionQueue.async { [weak self] in
            guard let self, let device = self.videoInput?.device else { return }
            self.applyExposureSettings(clamped, to: device)
        }
    }

    private nonisolated func applyExposureSettings(_ settings: ExposureSettings, to device: AVCaptureDevice) {
        do {
            try device.lockForConfiguration()
            defer { device.unlockForConfiguration() }

            // 1. Shutter & ISO
            if settings.isManualExposure {
                let minDuration = device.activeFormat.minExposureDuration
                let maxDuration = device.activeFormat.maxExposureDuration
                let requested = settings.shutterSpeed.cmTime
                let clampedDuration = CMTimeClampToRange(requested, range: CMTimeRange(start: minDuration, end: maxDuration))
                let clampedISO = min(max(settings.iso, device.activeFormat.minISO), device.activeFormat.maxISO)
                device.setExposureModeCustom(duration: clampedDuration, iso: clampedISO)
            } else if device.isExposureModeSupported(.continuousAutoExposure) {
                device.exposureMode = .continuousAutoExposure
            }

            // 2. White Balance (Kelvin 2000K-10000K + Tint -150..+150)
            if settings.isManualWhiteBalance {
                let tempAndTint = AVCaptureDevice.WhiteBalanceTemperatureAndTintValues(
                    temperature: settings.whiteBalanceKelvin,
                    tint: settings.whiteBalanceTint
                )
                let rawGains = device.deviceWhiteBalanceGains(for: tempAndTint)
                let maxGain = device.maxWhiteBalanceGain
                let clampedGains = AVCaptureDevice.WhiteBalanceGains(
                    redGain: min(max(rawGains.redGain, 1.0), maxGain),
                    greenGain: min(max(rawGains.greenGain, 1.0), maxGain),
                    blueGain: min(max(rawGains.blueGain, 1.0), maxGain)
                )
                device.setWhiteBalanceModeLocked(with: clampedGains)
            } else if device.isWhiteBalanceModeSupported(.continuousAutoWhiteBalance) {
                device.whiteBalanceMode = .continuousAutoWhiteBalance
            }

            // 3. Focus Position (0.0 - 1.0)
            if settings.isManualFocus && device.isLockingFocusWithCustomLensPositionSupported {
                let pos = min(max(settings.focusPosition, 0.0), 1.0)
                device.setFocusModeLocked(lensPosition: pos)
            } else if device.isFocusModeSupported(.continuousAutoFocus) {
                device.focusMode = .continuousAutoFocus
            }
        } catch {
            Task { @MainActor [weak self] in
                self?.errorMessage = "Failed to apply sensor settings: \(error.localizedDescription)"
            }
        }
    }

    // MARK: - Capture Format Switching

    func selectCaptureFormat(_ format: CaptureFormat) {
        let previousMode = captureFormat.mode
        captureFormat = format

        guard format.mode != previousMode else { return }

        sessionQueue.async { [weak self] in
            guard let self, self.isConfigured else { return }
            self.session.beginConfiguration()
            if format.isVideo && self.session.canSetSessionPreset(.hd4K3840x2160) {
                self.session.sessionPreset = .hd4K3840x2160
            } else if self.session.canSetSessionPreset(.photo) {
                self.session.sessionPreset = .photo
            }
            self.session.commitConfiguration()
        }
    }

    // MARK: - Photo & Bulb Capture

    func handleShutterTap() {
        if captureFormat.isVideo {
            toggleVideoRecording()
            return
        }

        if exposure.isManualExposure && exposure.shutterSpeed.isBulb {
            if isBulbCapturing {
                endBulbCapture()
            } else {
                beginBulbCapture()
            }
            return
        }

        capturePhoto()
    }

    private func beginBulbCapture() {
        isBulbCapturing = true
        bulbElapsedSeconds = 0
        bulbStartTimestamp = CFAbsoluteTimeGetCurrent()
        statusMessage = "Bulb exposure active — tap shutter to finish"

        bulbTimer?.invalidate()
        bulbTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.isBulbCapturing else { return }
                self.bulbElapsedSeconds = CFAbsoluteTimeGetCurrent() - self.bulbStartTimestamp
            }
        }
    }

    private func endBulbCapture() {
        bulbTimer?.invalidate()
        bulbTimer = nil
        isBulbCapturing = false
        statusMessage = String(format: "Capturing Bulb (%.1fs)...", bulbElapsedSeconds)
        capturePhoto()
    }

    func capturePhoto() {
        let format = captureFormat
        let mirror = mirrorToCustomAlbum

        sessionQueue.async { [weak self] in
            guard let self else { return }
            let settings = self.buildPhotoSettings(for: format)
            let coordinator = PhotoCaptureCoordinator(
                isRAW: format.isProRAW,
                onComplete: { [weak self] result in
                    Task { @MainActor [weak self] in
                        self?.activePhotoDelegates.removeValue(forKey: settings.uniqueID)
                    }
                    switch result {
                    case .success(let payload):
                        do {
                            try await self?.photoLibraryService.savePhoto(
                                primaryData: payload.primaryData,
                                isRAW: format.isProRAW,
                                alternateProcessedData: payload.alternateData,
                                mirrorToAlbum: mirror
                            )
                            await MainActor.run {
                                self?.statusMessage = "Saved \(format.rawValue) to Photos"
                            }
                        } catch {
                            await MainActor.run {
                                self?.errorMessage = error.localizedDescription
                            }
                        }
                    case .failure(let error):
                        await MainActor.run {
                            self?.errorMessage = error.localizedDescription
                        }
                    }
                }
            )

            Task { @MainActor [weak self] in
                self?.activePhotoDelegates[settings.uniqueID] = coordinator
            }
            self.photoOutput.capturePhoto(with: settings, delegate: coordinator)
        }
    }

    private nonisolated func buildPhotoSettings(for format: CaptureFormat) -> AVCapturePhotoSettings {
        if format.isProRAW,
           photoOutput.isAppleProRAWSupported,
           let rawFormat = photoOutput.availableRawPhotoPixelFormatTypes.first(where: {
               AVCapturePhotoOutput.isAppleProRAWPixelFormat($0)
           }) {
            let processedCodec: AVVideoCodecType = photoOutput.availablePhotoCodecTypes.contains(.hevc) ? .hevc : .jpeg
            let settings = AVCapturePhotoSettings(
                rawPixelFormatType: rawFormat,
                processedFormat: [AVVideoCodecKey: processedCodec]
            )
            configurePhotoDimensions(on: settings, targetMP: format.targetPhotoMegapixels)
            return settings
        }

        let codec: AVVideoCodecType
        if format == .jpeg {
            codec = .jpeg
        } else {
            codec = photoOutput.availablePhotoCodecTypes.contains(.hevc) ? .hevc : .jpeg
        }

        let settings = AVCapturePhotoSettings(format: [AVVideoCodecKey: codec])
        configurePhotoDimensions(on: settings, targetMP: nil)
        return settings
    }

    private nonisolated func configurePhotoDimensions(on settings: AVCapturePhotoSettings, targetMP: Int?) {
        guard let device = videoInput?.device else { return }
        let supported = device.activeFormat.supportedMaxPhotoDimensions
        guard !supported.isEmpty else { return }

        if targetMP == 48,
           let max48 = supported.max(by: { Int64($0.width) * Int64($0.height) < Int64($1.width) * Int64($1.height) }) {
            settings.maxPhotoDimensions = max48
        } else if let dim12 = supported.first(where: {
            let pixels = Int64($0.width) * Int64($0.height)
            return pixels >= 11_000_000 && pixels <= 14_000_000
        }) {
            settings.maxPhotoDimensions = dim12
        } else {
            settings.maxPhotoDimensions = photoOutput.maxPhotoDimensions
        }
    }

    // MARK: - 4K HEVC / ProRes Video Recording

    func toggleVideoRecording() {
        if isRecordingVideo {
            sessionQueue.async { [weak self] in
                self?.movieOutput.stopRecording()
            }
            return
        }

        let format = captureFormat
        sessionQueue.async { [weak self] in
            guard let self else { return }
            self.attachAudioInputIfPossible()

            if let connection = self.movieOutput.connection(with: .video) {
                let desiredCodec = format.videoCodec ?? .hevc
                let availableCodecs = self.movieOutput.availableVideoCodecTypes
                let chosenCodec = availableCodecs.contains(desiredCodec) ? desiredCodec : .hevc
                self.movieOutput.setOutputSettings([AVVideoCodecKey: chosenCodec], for: connection)
                if connection.isVideoRotationAngleSupported(90) {
                    connection.videoRotationAngle = 90
                }
            }

            let tempURL = FileManager.default.temporaryDirectory
                .appendingPathComponent("VulpesCam-\(UUID().uuidString)")
                .appendingPathExtension("mov")

            self.movieOutput.startRecording(to: tempURL, recordingDelegate: self)
            Task { @MainActor [weak self] in
                self?.isRecordingVideo = true
                self?.statusMessage = "Recording \(format.rawValue)..."
            }
        }
    }

    private nonisolated func attachAudioInputIfPossible() {
        guard audioInput == nil,
              AVCaptureDevice.authorizationStatus(for: .audio) == .authorized,
              let mic = AVCaptureDevice.default(for: .audio),
              let input = try? AVCaptureDeviceInput(device: mic),
              session.canAddInput(input) else {
            return
        }
        session.beginConfiguration()
        session.addInput(input)
        audioInput = input
        session.commitConfiguration()
    }
}

// MARK: - AVCaptureVideoDataOutputSampleBufferDelegate

extension CameraEngine: AVCaptureVideoDataOutputSampleBufferDelegate {
    nonisolated func captureOutput(
        _ output: AVCaptureOutput,
        didOutput sampleBuffer: CMSampleBuffer,
        from connection: AVCaptureConnection
    ) {
        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        Task { @MainActor [weak self] in
            self?.viewfinderRenderer?.updateFrame(pixelBuffer)
        }
    }
}

// MARK: - AVCaptureFileOutputRecordingDelegate

extension CameraEngine: AVCaptureFileOutputRecordingDelegate {
    nonisolated func fileOutput(
        _ output: AVCaptureFileOutput,
        didFinishRecordingTo outputFileURL: URL,
        from connections: [AVCaptureConnection],
        error: Error?
    ) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.isRecordingVideo = false
            if let error {
                self.errorMessage = "Video recording failed: \(error.localizedDescription)"
                return
            }

            let mirror = self.mirrorToCustomAlbum
            do {
                try await self.photoLibraryService.saveVideo(at: outputFileURL, mirrorToAlbum: mirror)
                self.statusMessage = "Saved \(self.captureFormat.rawValue) to Photos"
            } catch {
                self.errorMessage = error.localizedDescription
            }
        }
    }
}

// MARK: - PhotoCaptureCoordinator

private final class PhotoCaptureCoordinator: NSObject, AVCapturePhotoCaptureDelegate, @unchecked Sendable {
    struct Payload {
        let primaryData: Data
        let alternateData: Data?
    }

    private let isRAW: Bool
    private let onComplete: @Sendable (Result<Payload, Error>) async -> Void

    private var rawData: Data?
    private var processedData: Data?

    init(isRAW: Bool, onComplete: @escaping @Sendable (Result<Payload, Error>) async -> Void) {
        self.isRAW = isRAW
        self.onComplete = onComplete
    }

    func photoOutput(
        _ output: AVCapturePhotoOutput,
        didFinishProcessingPhoto photo: AVCapturePhoto,
        error: Error?
    ) {
        if let error {
            Task { await onComplete(.failure(error)) }
            return
        }
        guard let data = photo.fileDataRepresentation() else { return }
        if photo.isRawPhoto {
            rawData = data
        } else {
            processedData = data
        }
    }

    func photoOutput(
        _ output: AVCapturePhotoOutput,
        didFinishCaptureFor resolvedSettings: AVCaptureResolvedPhotoSettings,
        error: Error?
    ) {
        if let error {
            Task { await onComplete(.failure(error)) }
            return
        }

        if isRAW, let rawData {
            Task { await onComplete(.success(Payload(primaryData: rawData, alternateData: processedData))) }
        } else if let primary = processedData ?? rawData {
            Task { await onComplete(.success(Payload(primaryData: primary, alternateData: nil))) }
        } else {
            let err = NSError(domain: "VulpesCam", code: -1, userInfo: [NSLocalizedDescriptionKey: "No photo data captured."])
            Task { await onComplete(.failure(err)) }
        }
    }
}
