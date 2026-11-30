import AVFoundation
import Combine
import Foundation
import Photos
import UIKit

/// Thread-safe container for AVFoundation objects accessed exclusively on `sessionQueue`.
private final class CaptureSessionHolder: @unchecked Sendable {
    let session = AVCaptureSession()
    let sessionQueue = DispatchQueue(label: "com.vulpescam.session", qos: .userInitiated)
    let videoOutputQueue = DispatchQueue(label: "com.vulpescam.videoOutput", qos: .userInteractive)

    var videoInput: AVCaptureDeviceInput?
    var audioInput: AVCaptureDeviceInput?
    let videoDataOutput = AVCaptureVideoDataOutput()
    let photoOutput = AVCapturePhotoOutput()
    let movieOutput = AVCaptureMovieFileOutput()
    var viewfinderRenderer: MetalViewfinderRenderer?
    var isConfigured = false
    var basePinchDeviceZoom: CGFloat = 1.0
    var basePinchDisplayZoom: CGFloat = 1.0
}

/// Core AVFoundation sensor engine for VulpesCam.
/// Implements preview-first Deferred Start (<300ms cold-start target),
/// explicit physical lens switching with Macro Auto/On/Off, pinch-to-zoom,
/// full manual exposure/WB/focus, HEIF/JPEG/ProRAW 12&48MP photo capture,
/// and 4K HEVC/ProRes video recording.
@MainActor
final class CameraEngine: NSObject, ObservableObject {
    // MARK: - Published State

    @Published var selectedLens: LensOption = .wide24
    @Published var macroMode: MacroMode = .auto
    @Published var exposure: ExposureSettings = ExposureSettings()
    @Published var captureFormat: CaptureFormat = .heif
    @Published private(set) var displayZoomFactor: CGFloat = 1.0

    @Published private(set) var isSessionRunning: Bool = false
    @Published private(set) var isRecordingVideo: Bool = false
    @Published private(set) var isBulbCapturing: Bool = false
    @Published private(set) var bulbElapsedSeconds: Double = 0.0
    @Published private(set) var availableLenses: [LensOption] = LensOption.allCases
    @Published private(set) var supportsProRAW: Bool = false
    @Published private(set) var supports48MP: Bool = false
    @Published private(set) var supportsProRes: Bool = false
    @Published var statusMessage: String?
    @Published var errorMessage: String?

    // MARK: - Metal Viewfinder

    var viewfinderRenderer: MetalViewfinderRenderer? {
        hardware.viewfinderRenderer
    }

    // MARK: - AVFoundation Pipeline

    private let hardware = CaptureSessionHolder()
    private let photoLibraryService = PhotoLibraryService()
    private var bulbTimer: Timer?
    private var bulbStartTimestamp: CFAbsoluteTime = 0
    private var activePhotoDelegates: [Int64: PhotoCaptureCoordinator] = [:]

    override init() {
        super.init()
        hardware.viewfinderRenderer = MetalViewfinderRenderer()
    }

    // MARK: - Lifecycle & Cold-Start Pipeline

    func start() {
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
        let hw = hardware
        hw.sessionQueue.async {
            if hw.session.isRunning {
                hw.session.stopRunning()
            }
            Task { @MainActor [weak self] in
                self?.isSessionRunning = false
            }
        }
    }

    private func configureAndStartSession() {
        let initialLens = selectedLens
        let initialMacroMode = macroMode
        let initialFormat = captureFormat
        let initialExposure = exposure
        let hw = hardware

        hw.sessionQueue.async { [weak self] in
            guard let self else { return }

            if !hw.isConfigured {
                hw.session.beginConfiguration()
                hw.session.sessionPreset = initialFormat.isVideo ? .hd4K3840x2160 : .photo

                // 1. Primary video input + preview-critical VideoDataOutput (Deferred Start = false)
                if let (device, zoom) = Self.resolveDevice(
                    for: initialLens,
                    macroMode: initialMacroMode,
                    requiresPhysicalForManual: initialExposure.requiresPhysicalSensor
                ),
                   let input = try? AVCaptureDeviceInput(device: device),
                   hw.session.canAddInput(input) {
                    hw.session.addInput(input)
                    hw.videoInput = input
                    Self.applyZoom(zoom, to: device)
                }

                hw.videoDataOutput.videoSettings = [
                    kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32BGRA)
                ]
                hw.videoDataOutput.alwaysDiscardsLateVideoFrames = true
                hw.videoDataOutput.setSampleBufferDelegate(self, queue: hw.videoOutputQueue)
                if hw.session.canAddOutput(hw.videoDataOutput) {
                    hw.session.addOutput(hw.videoDataOutput)
                    DeferredStartHelper.configureDeferredStart(on: hw.videoDataOutput, enabled: false)
                    Self.configurePreviewConnection(on: hw.videoDataOutput)
                }

                // 2. Secondary outputs with Deferred Start = true for <300ms cold start
                if hw.session.canAddOutput(hw.photoOutput) {
                    hw.session.addOutput(hw.photoOutput)
                    DeferredStartHelper.configureDeferredStart(on: hw.photoOutput, enabled: true)
                    if hw.photoOutput.isAppleProRAWSupported {
                        hw.photoOutput.isAppleProRAWEnabled = true
                    }
                }

                if hw.session.canAddOutput(hw.movieOutput) {
                    hw.session.addOutput(hw.movieOutput)
                    DeferredStartHelper.configureDeferredStart(on: hw.movieOutput, enabled: true)
                }

                hw.session.commitConfiguration()
                hw.isConfigured = true
                self.refreshCapabilities(from: hw)
            }

            if !hw.session.isRunning {
                hw.session.startRunning()
                DeferredStartHelper.runDeferredStartIfNeeded(on: hw.session)
            }

            let running = hw.session.isRunning
            Task { @MainActor [weak self] in
                self?.isSessionRunning = running
            }
        }
    }

    private nonisolated static func configurePreviewConnection(on videoDataOutput: AVCaptureVideoDataOutput) {
        guard let connection = videoDataOutput.connection(with: .video) else { return }
        if connection.isVideoRotationAngleSupported(90) {
            connection.videoRotationAngle = 90
        }
    }

    private nonisolated func refreshCapabilities(from hw: CaptureSessionHolder) {
        let proRAW = hw.photoOutput.isAppleProRAWSupported
        let max48MP: Bool = {
            guard let device = hw.videoInput?.device else { return false }
            return device.activeFormat.supportedMaxPhotoDimensions.contains {
                Int64($0.width) * Int64($0.height) >= 40_000_000
            }
        }()
        let proRes = hw.movieOutput.availableVideoCodecTypes.contains(.proRes422)

        Task { @MainActor [weak self] in
            self?.supportsProRAW = proRAW
            self?.supports48MP = max48MP
            self?.supportsProRes = proRes
        }
    }

    // MARK: - Physical Lens Switching, Macro Mode & Pinch-to-Zoom

    func selectLens(_ lens: LensOption) {
        selectedLens = lens
        displayZoomFactor = Self.displayZoom(for: lens)
        reconfigureActiveDevice()
    }

    func setMacroMode(_ mode: MacroMode) {
        macroMode = mode
        displayZoomFactor = Self.displayZoom(for: selectedLens)
        reconfigureActiveDevice()
    }

    func beginPinchZoom() {
        let hw = hardware
        let currentDisplay = displayZoomFactor
        hw.sessionQueue.async {
            hw.basePinchDeviceZoom = hw.videoInput?.device.videoZoomFactor ?? 1.0
            hw.basePinchDisplayZoom = currentDisplay
        }
    }

    func updatePinchZoom(scale: CGFloat) {
        let hw = hardware
        hw.sessionQueue.async { [weak self] in
            guard let device = hw.videoInput?.device else { return }
            let minZoom = device.minAvailableVideoZoomFactor
            let maxZoom = min(device.activeFormat.videoMaxZoomFactor, 15.0)
            let clampedDeviceZoom = min(max(hw.basePinchDeviceZoom * scale, minZoom), maxZoom)
            Self.applyZoom(clampedDeviceZoom, to: device)

            let ratio = hw.basePinchDeviceZoom > 0 ? (clampedDeviceZoom / hw.basePinchDeviceZoom) : scale
            let updatedDisplay = min(max(hw.basePinchDisplayZoom * ratio, 0.5), 15.0)
            Task { @MainActor [weak self] in
                self?.displayZoomFactor = updatedDisplay
            }
        }
    }

    private func reconfigureActiveDevice() {
        let lens = selectedLens
        let currentMacro = macroMode
        let currentExposure = exposure
        let hw = hardware

        hw.sessionQueue.async { [weak self] in
            guard let self, hw.isConfigured else { return }
            guard let (targetDevice, zoomFactor) = Self.resolveDevice(
                for: lens,
                macroMode: currentMacro,
                requiresPhysicalForManual: currentExposure.requiresPhysicalSensor
            ) else {
                Task { @MainActor [weak self] in
                    self?.errorMessage = "Lens \(lens.rawValue) (\(lens.focalLengthLabel)) unavailable on this device."
                }
                return
            }

            if hw.videoInput?.device.uniqueID != targetDevice.uniqueID {
                hw.session.beginConfiguration()
                if let existing = hw.videoInput {
                    hw.session.removeInput(existing)
                }
                if let newInput = try? AVCaptureDeviceInput(device: targetDevice),
                   hw.session.canAddInput(newInput) {
                    hw.session.addInput(newInput)
                    hw.videoInput = newInput
                } else if let previous = hw.videoInput, hw.session.canAddInput(previous) {
                    hw.session.addInput(previous)
                }
                Self.configurePreviewConnection(on: hw.videoDataOutput)
                hw.session.commitConfiguration()
            }

            Self.applyZoom(zoomFactor, to: targetDevice)
            self.applyExposureSettings(currentExposure, to: targetDevice)
            self.refreshCapabilities(from: hw)
        }
    }

    private nonisolated static func displayZoom(for lens: LensOption) -> CGFloat {
        switch lens {
        case .ultraWide: return 0.5
        case .wide24: return 1.0
        case .wide28: return 1.2
        case .wide35: return 1.5
        case .wide48: return 2.0
        case .tele120: return 5.0
        }
    }

    private nonisolated static func resolveDevice(
        for lens: LensOption,
        macroMode: MacroMode,
        requiresPhysicalForManual: Bool
    ) -> (AVCaptureDevice, CGFloat)? {
        // Explicit Macro On: lock onto the ultra-wide close-focus lens without lens hopping,
        // cropping into the sensor to preserve the user's selected framing (e.g. 2.0x at 1x/24mm).
        if macroMode == .on {
            if let ultraWide = AVCaptureDevice.default(.builtInUltraWideCamera, for: .video, position: .back) {
                let cropZoom: CGFloat = lens == .ultraWide ? 1.0 : (2.0 * lens.wideFallbackZoomFactor)
                return (ultraWide, cropZoom)
            }
        }

        // Virtual multi-camera devices do NOT support custom manual exposure/ISO;
        // only use them when macroMode == .auto AND manual sensor controls are off.
        if macroMode == .auto && !requiresPhysicalForManual && lens != .ultraWide {
            if let triple = AVCaptureDevice.default(.builtInTripleCamera, for: .video, position: .back) {
                return (triple, 2.0 * lens.wideFallbackZoomFactor)
            }
            if let dualWide = AVCaptureDevice.default(.builtInDualWideCamera, for: .video, position: .back) {
                return (dualWide, 2.0 * lens.wideFallbackZoomFactor)
            }
        }

        if let physical = AVCaptureDevice.default(lens.physicalDeviceType, for: .video, position: .back) {
            return (physical, lens.deviceZoomFactor)
        }

        if let wide = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back) {
            return (wide, lens.wideFallbackZoomFactor)
        }
        return nil
    }

    private nonisolated static func applyZoom(_ zoomFactor: CGFloat, to device: AVCaptureDevice) {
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
        let wasRequiringPhysical = exposure.requiresPhysicalSensor
        exposure = clamped

        // If manual exposure/WB/focus was just toggled while on a virtual multi-camera (Macro: Auto),
        // switch to the physical sensor first so custom exposure/ISO never crashes.
        if clamped.requiresPhysicalSensor != wasRequiringPhysical && macroMode == .auto {
            reconfigureActiveDevice()
            return
        }

        let hw = hardware
        hw.sessionQueue.async { [weak self] in
            guard let self, let device = hw.videoInput?.device else { return }
            self.applyExposureSettings(clamped, to: device)
        }
    }

    private nonisolated func applyExposureSettings(_ settings: ExposureSettings, to device: AVCaptureDevice) {
        do {
            try device.lockForConfiguration()
            defer { device.unlockForConfiguration() }

            // 1. Shutter & ISO (guarded with isExposureModeSupported to prevent NSException crashes)
            if settings.isManualExposure && device.isExposureModeSupported(.custom) {
                let minDuration = device.activeFormat.minExposureDuration
                let maxDuration = device.activeFormat.maxExposureDuration
                let requested = settings.shutterSpeed.cmTime
                let clampedDuration = CMTimeClampToRange(requested, range: CMTimeRange(start: minDuration, end: maxDuration))
                let clampedISO = min(max(settings.iso, device.activeFormat.minISO), device.activeFormat.maxISO)
                device.setExposureModeCustom(duration: clampedDuration, iso: clampedISO)
            } else if !settings.isManualExposure && device.isExposureModeSupported(.continuousAutoExposure) {
                device.exposureMode = .continuousAutoExposure
            }

            // 2. White Balance (Kelvin 2000K-10000K + Tint -150..+150)
            if settings.isManualWhiteBalance && device.isWhiteBalanceModeSupported(.locked) {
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
            } else if !settings.isManualWhiteBalance && device.isWhiteBalanceModeSupported(.continuousAutoWhiteBalance) {
                device.whiteBalanceMode = .continuousAutoWhiteBalance
            }

            // 3. Focus Position (0.0 - 1.0)
            if settings.isManualFocus && device.isLockingFocusWithCustomLensPositionSupported {
                let pos = min(max(settings.focusPosition, 0.0), 1.0)
                device.setFocusModeLocked(lensPosition: pos)
            } else if !settings.isManualFocus && device.isFocusModeSupported(.continuousAutoFocus) {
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
        let hw = hardware

        hw.sessionQueue.async {
            guard hw.isConfigured else { return }
            hw.session.beginConfiguration()
            if format.isVideo && hw.session.canSetSessionPreset(.hd4K3840x2160) {
                hw.session.sessionPreset = .hd4K3840x2160
            } else if hw.session.canSetSessionPreset(.photo) {
                hw.session.sessionPreset = .photo
            }
            hw.session.commitConfiguration()
        }
    }

    func setCaptureMode(_ mode: CaptureMode) {
        guard mode != captureFormat.mode else { return }
        switch mode {
        case .photo:
            selectCaptureFormat(.heif)
        case .video:
            selectCaptureFormat(.video4KHEVC)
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
        let hw = hardware

        hw.sessionQueue.async { [weak self] in
            guard let self else { return }
            let settings = Self.buildPhotoSettings(for: format, hw: hw)
            let settingsID = settings.uniqueID
            let coordinator = PhotoCaptureCoordinator(
                isRAW: format.isProRAW,
                onComplete: { [weak self] result in
                    Task { @MainActor [weak self] in
                        self?.activePhotoDelegates.removeValue(forKey: settingsID)
                    }
                    switch result {
                    case .success(let payload):
                        do {
                            try await self?.photoLibraryService.savePhoto(
                                primaryData: payload.primaryData,
                                isRAW: format.isProRAW,
                                alternateProcessedData: payload.alternateData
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
                self?.activePhotoDelegates[settingsID] = coordinator
            }
            hw.photoOutput.capturePhoto(with: settings, delegate: coordinator)
        }
    }

    private nonisolated static func buildPhotoSettings(for format: CaptureFormat, hw: CaptureSessionHolder) -> AVCapturePhotoSettings {
        if format.isProRAW,
           hw.photoOutput.isAppleProRAWSupported,
           let rawFormat = hw.photoOutput.availableRawPhotoPixelFormatTypes.first(where: {
               AVCapturePhotoOutput.isAppleProRAWPixelFormat($0)
           }) {
            let processedCodec: AVVideoCodecType = hw.photoOutput.availablePhotoCodecTypes.contains(.hevc) ? .hevc : .jpeg
            let settings = AVCapturePhotoSettings(
                rawPixelFormatType: rawFormat,
                processedFormat: [AVVideoCodecKey: processedCodec]
            )
            configurePhotoDimensions(on: settings, targetMP: format.targetPhotoMegapixels, hw: hw)
            return settings
        }

        let codec: AVVideoCodecType
        if format == .jpeg {
            codec = .jpeg
        } else {
            codec = hw.photoOutput.availablePhotoCodecTypes.contains(.hevc) ? .hevc : .jpeg
        }

        let settings = AVCapturePhotoSettings(format: [AVVideoCodecKey: codec])
        configurePhotoDimensions(on: settings, targetMP: nil, hw: hw)
        return settings
    }

    private nonisolated static func configurePhotoDimensions(
        on settings: AVCapturePhotoSettings,
        targetMP: Int?,
        hw: CaptureSessionHolder
    ) {
        guard let device = hw.videoInput?.device else { return }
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
            settings.maxPhotoDimensions = hw.photoOutput.maxPhotoDimensions
        }
    }

    // MARK: - 4K HEVC / ProRes Video Recording

    func toggleVideoRecording() {
        let hw = hardware
        if isRecordingVideo {
            hw.sessionQueue.async {
                hw.movieOutput.stopRecording()
            }
            return
        }

        let format = captureFormat
        hw.sessionQueue.async { [weak self] in
            guard let self else { return }
            Self.attachAudioInputIfPossible(to: hw)

            if let connection = hw.movieOutput.connection(with: .video) {
                let desiredCodec = format.videoCodec ?? .hevc
                let availableCodecs = hw.movieOutput.availableVideoCodecTypes
                let chosenCodec = availableCodecs.contains(desiredCodec) ? desiredCodec : .hevc
                hw.movieOutput.setOutputSettings([AVVideoCodecKey: chosenCodec], for: connection)
                if connection.isVideoRotationAngleSupported(90) {
                    connection.videoRotationAngle = 90
                }
            }

            let tempURL = FileManager.default.temporaryDirectory
                .appendingPathComponent("VulpesCam-\(UUID().uuidString)")
                .appendingPathExtension("mov")

            hw.movieOutput.startRecording(to: tempURL, recordingDelegate: self)
            Task { @MainActor [weak self] in
                self?.isRecordingVideo = true
                self?.statusMessage = "Recording \(format.rawValue)..."
            }
        }
    }

    private nonisolated static func attachAudioInputIfPossible(to hw: CaptureSessionHolder) {
        guard hw.audioInput == nil,
              AVCaptureDevice.authorizationStatus(for: .audio) == .authorized,
              let mic = AVCaptureDevice.default(for: .audio),
              let input = try? AVCaptureDeviceInput(device: mic),
              hw.session.canAddInput(input) else {
            return
        }
        hw.session.beginConfiguration()
        hw.session.addInput(input)
        hw.audioInput = input
        hw.session.commitConfiguration()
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
        hardware.viewfinderRenderer?.updateFrame(pixelBuffer)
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

            do {
                try await self.photoLibraryService.saveVideo(at: outputFileURL)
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
