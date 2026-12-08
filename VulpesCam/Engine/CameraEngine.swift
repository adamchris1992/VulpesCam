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
    let audioOutputQueue = DispatchQueue(label: "com.vulpescam.audioOutput", qos: .userInteractive)
    let metadataOutputQueue = DispatchQueue(label: "com.vulpescam.metadataOutput", qos: .utility)

    var videoInput: AVCaptureDeviceInput?
    var audioInput: AVCaptureDeviceInput?
    let videoDataOutput = AVCaptureVideoDataOutput()
    let audioDataOutput = AVCaptureAudioDataOutput()
    let metadataOutput = AVCaptureMetadataOutput()
    let photoOutput = AVCapturePhotoOutput()
    let movieOutput = AVCaptureMovieFileOutput()
    var viewfinderRenderer: MetalViewfinderRenderer?
    var isConfigured = false
    var basePinchDeviceZoom: CGFloat = 1.0
    var basePinchDisplayZoom: CGFloat = 1.0
}

/// Core AVFoundation sensor engine for VulpesCam.
/// Stage 1 + Stage 2: Preview-first Deferred Start (<300ms), physical lens switching,
/// Macro Auto/On/Off, manual exposure/WB/focus, hardware metered EV offset,
/// live RGB histogram, 2x/4x focus loupe, split AF/AE reticle, flash modes,
/// two-stage shutter, cinema FPS/180° shutter angle/timecode, stereo audio metering,
/// storage countdown, and Stealth Orientation Lock.
@MainActor
final class CameraEngine: NSObject, ObservableObject {
    // MARK: - Published State (Photo & Shared)

    @Published var selectedLens: LensOption = .wide24
    @Published var macroMode: MacroMode = .auto
    @Published var exposure: ExposureSettings = ExposureSettings()
    @Published var captureFormat: CaptureFormat = .heif
    @Published var photoFormatKind: PhotoFormatKind = .heif
    @Published var photoResolution: PhotoResolution = .mp12
    @Published var flashMode: FlashMode = .auto
    @Published private(set) var cameraPosition: AVCaptureDevice.Position = .back
    @Published private(set) var displayZoomFactor: CGFloat = 1.0

    var isFrontCamera: Bool { cameraPosition == .front }

    @Published private(set) var isSessionRunning: Bool = false
    @Published private(set) var isRecordingVideo: Bool = false
    @Published private(set) var isBulbCapturing: Bool = false
    @Published private(set) var bulbElapsedSeconds: Double = 0.0
    @Published private(set) var isHalfPressLocked: Bool = false
    @Published private(set) var shutterBlinkTrigger: UInt64 = 0

    // Live Sensor & Viewfinder Telemetry
    @Published private(set) var meteredExposureOffset: Float = 0.0
    @Published private(set) var histogram: RGBHistogramData = .empty
    @Published private(set) var focusLoupeImage: CGImage?
    @Published var isFocusLoupeActive: Bool = false
    @Published var focusLoupeZoom: CGFloat = 2.0

    // AF/AE Reticle (normalized 0..1 in view coordinates)
    @Published var focusPoint: CGPoint?
    @Published var exposurePoint: CGPoint?
    @Published var isSplitReticle: Bool = false

    // Thumbnail Well & Latest Capture Review
    @Published private(set) var lastCapturedThumbnail: UIImage?
    @Published private(set) var lastCapturedImage: UIImage?
    @Published private(set) var lastCapturedSummary: String?

    // Hardware Capabilities
    @Published private(set) var availableLenses: [LensOption] = LensOption.allCases
    @Published private(set) var supportsProRAW: Bool = false
    @Published private(set) var supportsBayerRAW: Bool = false
    @Published private(set) var supports24MP: Bool = false
    @Published private(set) var supports48MP: Bool = false
    @Published private(set) var supportsProRes: Bool = false
    @Published private(set) var hasFlash: Bool = true

    // Cinema Video State
    @Published var videoFrameRate: VideoFrameRate = .fps24
    @Published var videoCodecPreset: VideoCodecPreset = .hevc10Bit
    @Published var timecodeMode: TimecodeMode = .runRecord
    @Published private(set) var timecodeString: String = "00:00:00:00"
    @Published private(set) var storageCountdown: String = "--:--:--"
    @Published var stealthOrientationLock: Bool = false

    // Stage 3 Monitoring, Color Science & External Storage
    @Published var monitoring = MonitoringSettings()
    @Published private(set) var bundledLUTs: [ParsedCubeLUT] = [CubeLUTParser.builtInRec709LUT()]
    private(set) var activeLUT: ParsedCubeLUT?

    // Stage 4 Custom Shooting Banks (C1 / C2 / C3) & Astro / Intervalometer
    @Published private(set) var presetBanks: [PresetBankID: ShootingPreset] = ShootingPreset.factoryDefaults
    @Published private(set) var activePresetBank: PresetBankID?
    @Published private(set) var activeISOCeiling: Float?
    @Published private(set) var antiShakeShutterEnabled: Bool = false
    @Published private(set) var activeShutterFloorSeconds: Double?
    @Published var astro = AstroSettings()
    @Published private(set) var isIntervalometerRunning: Bool = false
    @Published private(set) var intervalometerShotCount: Int = 0
    @Published private(set) var intervalometerCountdownSeconds: Double = 0

    @Published var statusMessage: String? {
        didSet {
            statusClearTask?.cancel()
            guard statusMessage != nil, !isBulbCapturing else { return }
            statusClearTask = Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 3_000_000_000)
                guard !Task.isCancelled else { return }
                self?.statusMessage = nil
            }
        }
    }
    @Published var errorMessage: String?
    @Published private(set) var detectedQRCode: QRCodePayload?

    // MARK: - Subservices

    let audioMonitor = AudioMonitorService()
    let tentacleSync = TentacleSyncService()
    let motionLevel = MotionLevelService()
    let externalStorage = ExternalStorageService()
    let orientationObserver = DeviceOrientationObserver()
    private let persistence = SessionPersistence()

    var viewfinderRenderer: MetalViewfinderRenderer? {
        hardware.viewfinderRenderer
    }

    // MARK: - Private Pipeline

    private let hardware = CaptureSessionHolder()
    private let photoLibraryService = PhotoLibraryService()
    private var bulbTimer: Timer?
    private var bulbStartTimestamp: CFAbsoluteTime = 0
    private var statusClearTask: Task<Void, Never>?
    private var qrExpirationTask: Task<Void, Never>?
    private var intervalometerTimer: Timer?
    private var nextIntervalShotTimestamp: CFAbsoluteTime = 0
    private var savedScreenBrightness: CGFloat?
    private var telemetryTimer: Timer?
    private var recordingStartTimestamp: CFAbsoluteTime?
    private var activePhotoDelegates: [Int64: PhotoCaptureCoordinator] = [:]

    override init() {
        super.init()
        let renderer = MetalViewfinderRenderer()
        renderer?.onHistogramUpdate = { [weak self] data in
            Task { @MainActor [weak self] in
                self?.histogram = data
            }
        }
        renderer?.onFocusLoupeUpdate = { [weak self] cgImage in
            Task { @MainActor [weak self] in
                self?.focusLoupeImage = cgImage
            }
        }
        hardware.viewfinderRenderer = renderer

        restoreRetainedPreferences()
        loadBundledLUTsIfNeeded()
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

            if AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined {
                _ = await AVCaptureDevice.requestAccess(for: .audio)
            }

            audioMonitor.refreshAudioInputs()
            configureAndStartSession()
            startTelemetryTimer()
        }
    }

    func stop() {
        telemetryTimer?.invalidate()
        telemetryTimer = nil
        tentacleSync.stopScanning()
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

    private func startTelemetryTimer() {
        telemetryTimer?.invalidate()
        var tickCount = 0
        telemetryTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 12.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                tickCount += 1
                self.pollSensorMeter()
                self.updateTimecode()
                if tickCount % 24 == 0 {
                    self.updateStorageCountdown()
                }
            }
        }
        updateStorageCountdown()
    }

    private func pollSensorMeter() {
        let hw = hardware
        hw.sessionQueue.async { [weak self] in
            guard let device = hw.videoInput?.device else { return }
            let offset = min(max(device.exposureTargetOffset, -3.0), 3.0)
            Task { @MainActor [weak self] in
                self?.meteredExposureOffset = offset
            }
        }
    }

    private func updateTimecode() {
        let fps = videoFrameRate.rawValue
        switch timecodeMode {
        case .runRecord:
            if isRecordingVideo, let start = recordingStartTimestamp {
                let elapsed = CFAbsoluteTimeGetCurrent() - start
                timecodeString = CinemaTelemetryFormatter.formatTimecode(seconds: elapsed, fps: fps)
            } else if !isRecordingVideo {
                timecodeString = "00:00:00:00"
            }
        case .timeOfDay:
            timecodeString = CinemaTelemetryFormatter.formatTimeOfDay(fps: fps)
        case .tentacleSync:
            if let synced = tentacleSync.syncedTimecode {
                timecodeString = synced
            } else {
                timecodeString = CinemaTelemetryFormatter.formatTimeOfDay(fps: fps)
            }
        }
    }

    func updateStorageCountdown() {
        let fps = videoFrameRate.rawValue
        let bps = videoCodecPreset.estimatedBytesPerSecond(fps: fps)
        let homeURL = URL(fileURLWithPath: NSHomeDirectory())
        if let values = try? homeURL.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]),
           let bytes = values.volumeAvailableCapacityForImportantUsage {
            storageCountdown = CinemaTelemetryFormatter.formatStorageCountdown(availableBytes: bytes, bytesPerSecond: bps)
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

                if let (device, zoom) = Self.resolveDevice(
                    for: initialLens,
                    position: .back,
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
                    Self.configurePreviewConnection(
                        on: hw.videoDataOutput,
                        device: hw.videoInput?.device
                    )
                }

                if hw.session.canAddOutput(hw.photoOutput) {
                    hw.session.addOutput(hw.photoOutput)
                    DeferredStartHelper.configureDeferredStart(on: hw.photoOutput, enabled: true)
                    hw.photoOutput.maxPhotoQualityPrioritization = .quality
                    if hw.photoOutput.isAppleProRAWSupported {
                        hw.photoOutput.isAppleProRAWEnabled = true
                    }
                }

                if hw.session.canAddOutput(hw.movieOutput) {
                    hw.session.addOutput(hw.movieOutput)
                    DeferredStartHelper.configureDeferredStart(on: hw.movieOutput, enabled: true)
                }

                if hw.session.canAddOutput(hw.metadataOutput) {
                    hw.session.addOutput(hw.metadataOutput)
                    DeferredStartHelper.configureDeferredStart(on: hw.metadataOutput, enabled: true)
                    hw.metadataOutput.setMetadataObjectsDelegate(self, queue: hw.metadataOutputQueue)
                    Self.configureMetadataObjectTypes(on: hw.metadataOutput, enabled: !initialFormat.isVideo)
                }

                Self.attachAudioInputAndMeterOutput(to: hw, delegate: self)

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

    private nonisolated static func attachAudioInputAndMeterOutput(
        to hw: CaptureSessionHolder,
        delegate: AVCaptureAudioDataOutputSampleBufferDelegate
    ) {
        guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else { return }
        if hw.audioInput == nil,
           let mic = AVCaptureDevice.default(for: .audio),
           let input = try? AVCaptureDeviceInput(device: mic),
           hw.session.canAddInput(input) {
            hw.session.addInput(input)
            hw.audioInput = input
        }
        hw.audioDataOutput.setSampleBufferDelegate(delegate, queue: hw.audioOutputQueue)
        if hw.session.canAddOutput(hw.audioDataOutput) {
            hw.session.addOutput(hw.audioDataOutput)
            DeferredStartHelper.configureDeferredStart(on: hw.audioDataOutput, enabled: true)
        }
    }

    private nonisolated static func configureMetadataObjectTypes(
        on metadataOutput: AVCaptureMetadataOutput,
        enabled: Bool
    ) {
        if enabled && metadataOutput.availableMetadataObjectTypes.contains(.qr) {
            metadataOutput.metadataObjectTypes = [.qr]
        } else {
            metadataOutput.metadataObjectTypes = []
        }
    }

    private nonisolated static func configurePreviewConnection(
        on videoDataOutput: AVCaptureVideoDataOutput,
        mirrored: Bool = false,
        device: AVCaptureDevice? = nil
    ) {
        guard let connection = videoDataOutput.connection(with: .video) else { return }
        if connection.isVideoRotationAngleSupported(90) {
            connection.videoRotationAngle = 90
        }
        if connection.isVideoMirroringSupported {
            connection.automaticallyAdjustsVideoMirroring = false
            connection.isVideoMirrored = mirrored
        }
        applyVideoStabilization(to: connection, device: device, isPreview: true)
    }

    private nonisolated static func applyVideoStabilization(
        to connection: AVCaptureConnection,
        device: AVCaptureDevice?,
        isPreview: Bool
    ) {
        guard connection.isVideoStabilizationSupported else { return }
        let preferredModes: [AVCaptureVideoStabilizationMode]
        if isPreview {
            if #available(iOS 17.0, *) {
                preferredModes = [.previewOptimized, .standard, .auto]
            } else {
                preferredModes = [.standard, .auto]
            }
        } else {
            preferredModes = [.cinematicExtended, .cinematic, .standard, .auto]
        }

        if let device {
            if let best = preferredModes.first(where: { device.activeFormat.isVideoStabilizationModeSupported($0) }) {
                connection.preferredVideoStabilizationMode = best
            }
        } else {
            connection.preferredVideoStabilizationMode = isPreview ? .standard : .auto
        }
    }

    private nonisolated func refreshCapabilities(from hw: CaptureSessionHolder) {
        let proRAW = hw.photoOutput.isAppleProRAWSupported
        let bayerRAW = hw.photoOutput.availableRawPhotoPixelFormatTypes.contains {
            !AVCapturePhotoOutput.isAppleProRAWPixelFormat($0)
        }
        let dims = hw.videoInput?.device.activeFormat.supportedMaxPhotoDimensions ?? []
        let max24MP = dims.contains {
            let px = Int64($0.width) * Int64($0.height)
            return px >= 20_000_000 && px < 40_000_000
        }
        let max48MP = dims.contains { Int64($0.width) * Int64($0.height) >= 40_000_000 }
        let proRes = hw.movieOutput.availableVideoCodecTypes.contains(.proRes422HQ)
            || hw.movieOutput.availableVideoCodecTypes.contains(.proRes422)
        let flashAvail = hw.videoInput?.device.hasFlash ?? false

        Task { @MainActor [weak self] in
            self?.supportsProRAW = proRAW
            self?.supportsBayerRAW = bayerRAW
            self?.supports24MP = max24MP
            self?.supports48MP = max48MP
            self?.supportsProRes = proRes
            self?.hasFlash = flashAvail
        }
    }

    // MARK: - Flash Control

    func cycleFlashMode() {
        flashMode = flashMode.next()
        saveRetainedPreferences()
        HapticsManager.shared.detent()
        if captureFormat.isVideo {
            applyVideoTorchIfNeeded()
        }
    }

    private func applyVideoTorchIfNeeded() {
        let mode = flashMode
        let hw = hardware
        hw.sessionQueue.async {
            guard let device = hw.videoInput?.device, device.hasTorch else { return }
            do {
                try device.lockForConfiguration()
                switch mode {
                case .on:
                    if device.isTorchModeSupported(.on) {
                        try device.setTorchModeOn(level: 0.85)
                    }
                case .auto:
                    if device.isTorchModeSupported(.auto) {
                        device.torchMode = .auto
                    } else {
                        device.torchMode = .off
                    }
                case .off:
                    if device.isTorchModeSupported(.off) {
                        device.torchMode = .off
                    }
                }
                device.unlockForConfiguration()
            } catch {
                // Ignore transient torch lock error
            }
        }
    }

    // MARK: - Physical Lens Switching, Macro Mode & Pinch-to-Zoom

    func selectLens(_ lens: LensOption) {
        selectedLens = lens
        displayZoomFactor = Self.displayZoom(for: lens)
        HapticsManager.shared.detent()
        reconfigureActiveDevice()
    }

    func setMacroMode(_ mode: MacroMode) {
        macroMode = mode
        displayZoomFactor = Self.displayZoom(for: selectedLens)
        saveRetainedPreferences()
        HapticsManager.shared.detent()
        reconfigureActiveDevice()
    }

    func toggleCameraPosition() {
        cameraPosition = (cameraPosition == .back) ? .front : .back
        displayZoomFactor = cameraPosition == .front ? 1.0 : Self.displayZoom(for: selectedLens)
        focusPoint = nil
        exposurePoint = nil
        isSplitReticle = false
        if cameraPosition == .front {
            if photoFormatKind != .heif {
                photoFormatKind = .heif
            }
            if videoFrameRate.rawValue > 60.0 {
                videoFrameRate = .fps30
            }
            if videoCodecPreset == .proRes422HQ || videoCodecPreset == .proResRAW {
                videoCodecPreset = .hevc10Bit
            }
            if monitoring.colorProfile == .appleLog {
                monitoring.colorProfile = .standard
            }
        }
        reconfigureActiveDevice()
        HapticsManager.shared.detent()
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
        let position = cameraPosition
        let currentMacro = macroMode
        let currentExposure = exposure
        let shouldScanQR = !captureFormat.isVideo
        let hw = hardware

        hw.sessionQueue.async { [weak self] in
            guard let self, hw.isConfigured else { return }
            guard let (targetDevice, zoomFactor) = Self.resolveDevice(
                for: lens,
                position: position,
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
                Self.configurePreviewConnection(
                    on: hw.videoDataOutput,
                    mirrored: position == .front,
                    device: targetDevice
                )
                hw.session.commitConfiguration()
                Self.configureMetadataObjectTypes(on: hw.metadataOutput, enabled: shouldScanQR)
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
        position: AVCaptureDevice.Position = .back,
        macroMode: MacroMode,
        requiresPhysicalForManual: Bool
    ) -> (AVCaptureDevice, CGFloat)? {
        if position == .front {
            if let trueDepth = AVCaptureDevice.default(.builtInTrueDepthCamera, for: .video, position: .front) {
                return (trueDepth, 1.0)
            }
            if let frontWide = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .front) {
                return (frontWide, 1.0)
            }
            return nil
        }

        // Force 5x to always use the physical telephoto sensor regardless of lighting
        if lens == .tele120 {
            if let tele = AVCaptureDevice.default(.builtInTelephotoCamera, for: .video, position: .back) {
                return (tele, 1.0)
            }
            if let wide = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back) {
                return (wide, lens.wideFallbackZoomFactor)
            }
            return nil
        }

        if macroMode == .on {
            if let ultraWide = AVCaptureDevice.default(.builtInUltraWideCamera, for: .video, position: .back) {
                let cropZoom: CGFloat = lens == .ultraWide ? 1.0 : (2.0 * lens.wideFallbackZoomFactor)
                return (ultraWide, cropZoom)
            }
        }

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
            // Ignore transient lock error
        }
    }

    // MARK: - Manual Exposure, White Balance, Focus & Focus Loupe

    func updateExposure(_ newExposure: ExposureSettings) {
        var clamped = newExposure
        clamped.clampAll()
        let wasRequiringPhysical = exposure.requiresPhysicalSensor
        exposure = clamped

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

    func setFocusLoupe(active: Bool, zoom: CGFloat? = nil) {
        if let zoom {
            focusLoupeZoom = zoom
        }
        isFocusLoupeActive = active
        let targetPoint = focusPoint ?? CGPoint(x: 0.5, y: 0.5)
        hardware.viewfinderRenderer?.setFocusLoupe(
            enabled: active,
            zoom: focusLoupeZoom,
            normalizedPoint: targetPoint
        )
    }

    func resetAllToAuto() {
        var updated = exposure
        updated.isManualExposure = false
        updated.isManualWhiteBalance = false
        updated.isManualFocus = false
        updated.evBias = 0.0
        focusPoint = nil
        exposurePoint = nil
        isSplitReticle = false
        HapticsManager.shared.detent()
        updateExposure(updated)
        applyPointOfInterest(focus: CGPoint(x: 0.5, y: 0.5), exposure: CGPoint(x: 0.5, y: 0.5), alreadySensorSpace: true)
    }

    func resetReticle() {
        focusPoint = nil
        exposurePoint = nil
        isSplitReticle = false
        HapticsManager.shared.tick()
        applyPointOfInterest(focus: CGPoint(x: 0.5, y: 0.5), exposure: CGPoint(x: 0.5, y: 0.5), alreadySensorSpace: true)
    }

    func resetParameterToAuto(_ param: ManualParameter) {
        var updated = exposure
        switch param {
        case .ev:
            updated.evBias = 0.0
        case .shutter, .iso:
            updated.isManualExposure = false
        case .wb:
            updated.isManualWhiteBalance = false
        case .focus:
            updated.isManualFocus = false
        }
        HapticsManager.shared.detent()
        updateExposure(updated)
    }

    private nonisolated func applyExposureSettings(_ settings: ExposureSettings, to device: AVCaptureDevice) {
        do {
            try device.lockForConfiguration()
            defer { device.unlockForConfiguration() }

            if settings.isManualExposure && device.isExposureModeSupported(.custom) {
                let minDuration = device.activeFormat.minExposureDuration
                let maxDuration = device.activeFormat.maxExposureDuration
                let requested = settings.shutterSpeed.cmTime
                let clampedDuration = CMTimeClampToRange(requested, range: CMTimeRange(start: minDuration, end: maxDuration))
                let clampedISO = min(max(settings.iso, device.activeFormat.minISO), device.activeFormat.maxISO)
                device.setExposureModeCustom(duration: clampedDuration, iso: clampedISO)
            } else {
                if device.isExposureModeSupported(.continuousAutoExposure) {
                    device.exposureMode = .continuousAutoExposure
                }
                let minBias = device.minExposureTargetBias
                let maxBias = device.maxExposureTargetBias
                let clampedBias = min(max(settings.evBias, minBias), maxBias)
                device.setExposureTargetBias(clampedBias)
            }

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

    // MARK: - Tap-to-Focus & Split AF/AE Reticle

    func setCombinedFocusAndExposure(at normalizedPoint: CGPoint) {
        let clamped = CGPoint(
            x: min(max(normalizedPoint.x, 0.02), 0.98),
            y: min(max(normalizedPoint.y, 0.02), 0.98)
        )
        focusPoint = clamped
        exposurePoint = clamped
        isSplitReticle = false
        HapticsManager.shared.tick()

        applyPointOfInterest(focus: clamped, exposure: clamped)
    }

    func setSplitFocusPoint(_ normalizedPoint: CGPoint) {
        let clamped = CGPoint(
            x: min(max(normalizedPoint.x, 0.02), 0.98),
            y: min(max(normalizedPoint.y, 0.02), 0.98)
        )
        focusPoint = clamped
        isSplitReticle = true
        applyPointOfInterest(focus: clamped, exposure: nil)
    }

    func setSplitExposurePoint(_ normalizedPoint: CGPoint) {
        let clamped = CGPoint(
            x: min(max(normalizedPoint.x, 0.02), 0.98),
            y: min(max(normalizedPoint.y, 0.02), 0.98)
        )
        exposurePoint = clamped
        isSplitReticle = true
        applyPointOfInterest(focus: nil, exposure: clamped)
    }

    /// Converts portrait UI normalized coordinates (origin top-left) to AVFoundation
    /// back-camera sensor coordinates (landscape-right native orientation, 90° rotated).
    nonisolated static func sensorPoint(fromPortraitNormalized point: CGPoint) -> CGPoint {
        let x = min(max(point.x, 0.0), 1.0)
        let y = min(max(point.y, 0.0), 1.0)
        return CGPoint(x: y, y: 1.0 - x)
    }

    private func applyPointOfInterest(
        focus: CGPoint?,
        exposure expPt: CGPoint?,
        alreadySensorSpace: Bool = false
    ) {
        let hw = hardware
        let manualFocus = exposure.isManualFocus
        let manualExp = exposure.isManualExposure
        let sensorFocus = focus.map { alreadySensorSpace ? $0 : Self.sensorPoint(fromPortraitNormalized: $0) }
        let sensorExp = expPt.map { alreadySensorSpace ? $0 : Self.sensorPoint(fromPortraitNormalized: $0) }

        hw.sessionQueue.async {
            guard let device = hw.videoInput?.device else { return }
            do {
                try device.lockForConfiguration()
                if let sensorFocus, !manualFocus, device.isFocusPointOfInterestSupported {
                    device.focusPointOfInterest = sensorFocus
                    if device.isFocusModeSupported(.continuousAutoFocus) {
                        device.focusMode = .continuousAutoFocus
                    }
                }
                if let sensorExp, !manualExp, device.isExposurePointOfInterestSupported {
                    device.exposurePointOfInterest = sensorExp
                    if device.isExposureModeSupported(.continuousAutoExposure) {
                        device.exposureMode = .continuousAutoExposure
                    }
                }
                device.unlockForConfiguration()
            } catch {
                // Ignore transient lock failure
            }
        }
    }

    // MARK: - Two-Stage Shutter

    func beginShutterHalfPress() {
        guard !captureFormat.isVideo, !isHalfPressLocked else { return }
        isHalfPressLocked = true

        let hw = hardware
        hw.sessionQueue.async {
            guard let device = hw.videoInput?.device else { return }
            do {
                try device.lockForConfiguration()
                if device.isFocusModeSupported(.locked) {
                    device.focusMode = .locked
                }
                if device.isExposureModeSupported(.locked) {
                    device.exposureMode = .locked
                }
                device.unlockForConfiguration()
            } catch {}
        }
    }

    func completeShutterPress() {
        let wasLocked = isHalfPressLocked
        isHalfPressLocked = false
        handleShutterTap()

        if wasLocked {
            let currentExp = exposure
            let hw = hardware
            hw.sessionQueue.async { [weak self] in
                guard let self, let device = hw.videoInput?.device else { return }
                self.applyExposureSettings(currentExp, to: device)
            }
        }
    }

    // MARK: - Format & Cinema Mode Switching

    func selectPhotoFormat(_ kind: PhotoFormatKind) {
        photoFormatKind = kind
        if kind == .p0RAW && photoResolution == .mp24 {
            photoResolution = .mp12
        }
        saveRetainedPreferences()
        HapticsManager.shared.detent()
        switch kind {
        case .heif:
            selectCaptureFormat(.heif)
        case .proRAW, .p0RAW, .rawPlusHEIF:
            selectCaptureFormat(photoResolution == .mp48 ? .proRAW48 : .proRAW12)
        }
    }

    func selectPhotoResolution(_ res: PhotoResolution) {
        photoResolution = res
        saveRetainedPreferences()
        HapticsManager.shared.detent()
        if photoFormatKind.includesRAW {
            selectCaptureFormat(res == .mp48 ? .proRAW48 : .proRAW12)
        }
    }

    func selectCaptureFormat(_ format: CaptureFormat) {
        let previousMode = captureFormat.mode
        captureFormat = format
        saveRetainedPreferences()

        guard format.mode != previousMode else { return }
        let hw = hardware
        let lens = selectedLens
        let position = cameraPosition
        let currentMacro = macroMode
        let currentExposure = exposure

        hw.sessionQueue.async { [weak self] in
            guard let self, hw.isConfigured else { return }
            hw.session.beginConfiguration()
            if format.isVideo && hw.session.canSetSessionPreset(.hd4K3840x2160) {
                hw.session.sessionPreset = .hd4K3840x2160
            } else if hw.session.canSetSessionPreset(.photo) {
                hw.session.sessionPreset = .photo
            }
            hw.session.commitConfiguration()
            Self.configureMetadataObjectTypes(on: hw.metadataOutput, enabled: !format.isVideo)

            if format.isVideo {
                Task { @MainActor [weak self] in
                    self?.dismissDetectedQRCode()
                }
            }

            // Changing sessionPreset resets device.videoZoomFactor to 1.0 (0.5x on triple camera);
            // immediately restore the selected lens zoom factor and exposure settings.
            if let (targetDevice, zoomFactor) = Self.resolveDevice(
                for: lens,
                position: position,
                macroMode: currentMacro,
                requiresPhysicalForManual: currentExposure.requiresPhysicalSensor
            ) {
                Self.applyZoom(zoomFactor, to: targetDevice)
                self.applyExposureSettings(currentExposure, to: targetDevice)
                let restoredDisplay = position == .front ? 1.0 : Self.displayZoom(for: lens)
                Task { @MainActor [weak self] in
                    self?.displayZoomFactor = restoredDisplay
                }
            }
            self.refreshCapabilities(from: hw)
        }
    }

    func setCaptureMode(_ mode: CaptureMode) {
        guard mode != captureFormat.mode else { return }
        HapticsManager.shared.detent()
        switch mode {
        case .photo:
            selectPhotoFormat(photoFormatKind)
        case .video:
            selectCaptureFormat(videoCodecPreset == .proRes422HQ || videoCodecPreset == .proResRAW ? .video4KProRes : .video4KHEVC)
        }
    }

    func setVideoFrameRate(_ fps: VideoFrameRate) {
        videoFrameRate = fps
        saveRetainedPreferences()
        HapticsManager.shared.detent()

        if exposure.isShutterAngleLocked {
            var updated = exposure
            updated.isManualExposure = true
            updated.shutterSpeed = ShutterSpeed.fromShutterAngle(updated.shutterAngleDegrees, fps: fps.rawValue)
            updateExposure(updated)
        }

        let hw = hardware
        hw.sessionQueue.async {
            guard let device = hw.videoInput?.device else { return }
            let targetDuration = CMTime(value: 1, timescale: CMTimeScale(fps.rawValue.rounded()))
            let isSupported = device.activeFormat.videoSupportedFrameRateRanges.contains { range in
                fps.rawValue >= range.minFrameRate && fps.rawValue <= range.maxFrameRate
            }
            guard isSupported else { return }
            do {
                try device.lockForConfiguration()
                device.activeVideoMinFrameDuration = targetDuration
                device.activeVideoMaxFrameDuration = targetDuration
                device.unlockForConfiguration()
            } catch {}
        }
        updateStorageCountdown()
    }

    func setVideoCodecPreset(_ preset: VideoCodecPreset) {
        videoCodecPreset = preset
        HapticsManager.shared.detent()
        if preset == .proRes422HQ || preset == .proResRAW {
            selectCaptureFormat(.video4KProRes)
        } else {
            selectCaptureFormat(.video4KHEVC)
        }
        updateStorageCountdown()
    }

    func setTimecodeMode(_ mode: TimecodeMode) {
        timecodeMode = mode
        HapticsManager.shared.detent()
        if mode == .tentacleSync {
            tentacleSync.startScanning()
        } else {
            tentacleSync.stopScanning()
        }
    }

    func toggleStealthOrientationLock() {
        stealthOrientationLock.toggle()
        HapticsManager.shared.detent()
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
        let formatKind = photoFormatKind
        let resolution = photoResolution
        let currentFlash = flashMode
        let hw = hardware
        let captureAngle = orientationObserver.captureVideoRotationAngle(isFrontCamera: cameraPosition == .front)

        hw.sessionQueue.async { [weak self] in
            if let photoConnection = hw.photoOutput.connection(with: .video),
               photoConnection.isVideoRotationAngleSupported(captureAngle) {
                photoConnection.videoRotationAngle = captureAngle
            }
            let settings = Self.buildPhotoSettings(
                for: formatKind,
                resolution: resolution,
                flashMode: currentFlash,
                hw: hw
            )
            let settingsID = settings.uniqueID
            let isRAW = formatKind.includesRAW
            let coordinator = PhotoCaptureCoordinator(
                isRAW: isRAW,
                onWillCapture: { [weak self] in
                    Task { @MainActor [weak self] in
                        self?.triggerLeafShutterBlink()
                    }
                },
                onComplete: { [weak self] result in
                    await self?.handlePhotoCaptureResult(
                        result,
                        settingsID: settingsID,
                        formatKind: formatKind,
                        resolution: resolution
                    )
                }
            )

            Task { @MainActor [weak self] in
                self?.activePhotoDelegates[settingsID] = coordinator
            }
            hw.photoOutput.capturePhoto(with: settings, delegate: coordinator)
        }
    }

    func triggerLeafShutterBlink() {
        shutterBlinkTrigger &+= 1
    }

    private func handlePhotoCaptureResult(
        _ result: Result<PhotoCaptureCoordinator.Payload, Error>,
        settingsID: Int64,
        formatKind: PhotoFormatKind,
        resolution: PhotoResolution
    ) async {
        activePhotoDelegates.removeValue(forKey: settingsID)
        switch result {
        case .success(let payload):
            var primaryToSave = payload.primaryData
            var alternateToSave = payload.alternateData

            if monitoring.lutApplicationMode == .bakeIntoCapture,
               let renderer = hardware.viewfinderRenderer {
                if formatKind.includesRAW, let alt = alternateToSave {
                    alternateToSave = renderer.bakeLookIfNeeded(
                        imageData: alt,
                        lut: activeLUT,
                        halation: monitoring.halationEnabled,
                        grain: monitoring.filmGrainEnabled
                    )
                } else if !formatKind.includesRAW {
                    primaryToSave = renderer.bakeLookIfNeeded(
                        imageData: primaryToSave,
                        lut: activeLUT,
                        halation: monitoring.halationEnabled,
                        grain: monitoring.filmGrainEnabled
                    )
                }
            }

            if let thumbSource = alternateToSave ?? Optional(primaryToSave),
               let uiImage = UIImage(data: thumbSource) {
                lastCapturedThumbnail = uiImage
                lastCapturedImage = uiImage
                lastCapturedSummary = "\(formatKind.rawValue) • \(resolution.label)"
            }

            if externalStorage.isReadyForExternalWrite, let folder = externalStorage.externalFolderURL {
                do {
                    let ext = formatKind.includesRAW ? "dng" : "heic"
                    let dest = ExternalStorageService.makeCaptureURL(in: folder, prefix: "VulpesCam", ext: ext)
                    try primaryToSave.write(to: dest)
                    if let alt = alternateToSave {
                        let altDest = ExternalStorageService.makeCaptureURL(in: folder, prefix: "VulpesCam", ext: "heic")
                        try alt.write(to: altDest)
                    }
                    statusMessage = "Saved \(formatKind.rawValue) to \(externalStorage.destinationName)"
                    return
                } catch {
                    errorMessage = "USB-C write failed: \(error.localizedDescription)"
                    return
                }
            }

            do {
                try await photoLibraryService.savePhoto(
                    primaryData: primaryToSave,
                    isRAW: formatKind.includesRAW,
                    alternateProcessedData: alternateToSave
                )
                statusMessage = "Saved \(formatKind.rawValue) \(resolution.label)"
            } catch {
                errorMessage = error.localizedDescription
            }
        case .failure(let error):
            errorMessage = error.localizedDescription
        }
    }

    private nonisolated static func buildPhotoSettings(
        for formatKind: PhotoFormatKind,
        resolution: PhotoResolution,
        flashMode: FlashMode,
        hw: CaptureSessionHolder
    ) -> AVCapturePhotoSettings {
        let processedCodec: AVVideoCodecType = hw.photoOutput.availablePhotoCodecTypes.contains(.hevc) ? .hevc : .jpeg
        let settings: AVCapturePhotoSettings

        switch formatKind {
        case .proRAW:
            if hw.photoOutput.isAppleProRAWSupported,
               let rawFormat = hw.photoOutput.availableRawPhotoPixelFormatTypes.first(where: {
                   AVCapturePhotoOutput.isAppleProRAWPixelFormat($0)
               }) {
                settings = AVCapturePhotoSettings(
                    rawPixelFormatType: rawFormat,
                    processedFormat: [AVVideoCodecKey: processedCodec]
                )
            } else {
                settings = AVCapturePhotoSettings(format: [AVVideoCodecKey: processedCodec])
            }
        case .p0RAW:
            if let bayerRaw = hw.photoOutput.availableRawPhotoPixelFormatTypes.first(where: {
                !AVCapturePhotoOutput.isAppleProRAWPixelFormat($0)
            }) {
                // Process Zero: single-exposure 12/14-bit Bayer DNG + natural-contrast HEIF,
                // bypassing multi-frame Deep Fusion / Smart HDR via .speed prioritization.
                settings = AVCapturePhotoSettings(
                    rawPixelFormatType: bayerRaw,
                    processedFormat: [AVVideoCodecKey: processedCodec]
                )
                settings.photoQualityPrioritization = .speed
                if #available(iOS 17.0, *) {
                    settings.isAutoVirtualDeviceFusionEnabled = false
                }
                settings.isAutoRedEyeReductionEnabled = false
            } else if hw.photoOutput.isAppleProRAWSupported,
                      let proRaw = hw.photoOutput.availableRawPhotoPixelFormatTypes.first(where: {
                          AVCapturePhotoOutput.isAppleProRAWPixelFormat($0)
                      }) {
                settings = AVCapturePhotoSettings(
                    rawPixelFormatType: proRaw,
                    processedFormat: [AVVideoCodecKey: processedCodec]
                )
                settings.photoQualityPrioritization = .speed
            } else {
                settings = AVCapturePhotoSettings(format: [AVVideoCodecKey: processedCodec])
            }
        case .rawPlusHEIF:
            if let bayerRaw = hw.photoOutput.availableRawPhotoPixelFormatTypes.first(where: {
                !AVCapturePhotoOutput.isAppleProRAWPixelFormat($0)
            }) {
                settings = AVCapturePhotoSettings(
                    rawPixelFormatType: bayerRaw,
                    processedFormat: [AVVideoCodecKey: processedCodec]
                )
            } else if hw.photoOutput.isAppleProRAWSupported,
                      let proRaw = hw.photoOutput.availableRawPhotoPixelFormatTypes.first(where: {
                          AVCapturePhotoOutput.isAppleProRAWPixelFormat($0)
                      }) {
                settings = AVCapturePhotoSettings(
                    rawPixelFormatType: proRaw,
                    processedFormat: [AVVideoCodecKey: processedCodec]
                )
            } else {
                settings = AVCapturePhotoSettings(format: [AVVideoCodecKey: processedCodec])
            }
        case .heif:
            settings = AVCapturePhotoSettings(format: [AVVideoCodecKey: processedCodec])
        }

        if formatKind != .p0RAW {
            settings.photoQualityPrioritization = hw.photoOutput.maxPhotoQualityPrioritization
        }

        if hw.photoOutput.supportedFlashModes.contains(flashMode.avFlashMode) {
            settings.flashMode = flashMode.avFlashMode
        }

        configurePhotoDimensions(on: settings, targetMP: resolution.rawValue, hw: hw)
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
        } else if targetMP == 24,
                  let dim24 = supported.first(where: {
                      let pixels = Int64($0.width) * Int64($0.height)
                      return pixels >= 20_000_000 && pixels < 40_000_000
                  }) {
            settings.maxPhotoDimensions = dim24
        } else if let dim12 = supported.first(where: {
            let pixels = Int64($0.width) * Int64($0.height)
            return pixels >= 11_000_000 && pixels <= 15_000_000
        }) {
            settings.maxPhotoDimensions = dim12
        } else {
            settings.maxPhotoDimensions = hw.photoOutput.maxPhotoDimensions
        }
    }

    // MARK: - Stage 3 Monitoring, Color Science & 3D LUTs

    func updateMonitoring(_ updated: MonitoringSettings) {
        monitoring = updated
        motionLevel.setEnabled(updated.horizonLevelEnabled)
        hardware.viewfinderRenderer?.updateMonitoring(updated, lut: activeLUT)
        saveRetainedPreferences()
        HapticsManager.shared.tick()
    }

    func setColorProfile(_ profile: ColorProfile) {
        monitoring.colorProfile = profile
        let hw = hardware
        hw.sessionQueue.async { [weak self] in
            guard let device = hw.videoInput?.device else { return }
            do {
                try device.lockForConfiguration()
                defer { device.unlockForConfiguration() }

                if profile == .appleLog {
                    if #available(iOS 17.0, *),
                       device.activeFormat.supportedColorSpaces.contains(.appleLog) {
                        device.activeColorSpace = .appleLog
                    } else {
                        Task { @MainActor [weak self] in
                            self?.statusMessage = "Apple Log not supported on this lens/preset"
                        }
                    }
                } else if device.activeFormat.supportedColorSpaces.contains(.P3_D65) {
                    device.activeColorSpace = .P3_D65
                } else {
                    device.activeColorSpace = .sRGB
                }
            } catch {
                // Ignore transient color space configuration error
            }
        }
        updateMonitoring(monitoring)
    }

    func applyBuiltInLUT() {
        let lut = CubeLUTParser.builtInRec709LUT()
        selectBundledLUT(lut)
    }

    func loadBundledLUTsIfNeeded() {
        guard bundledLUTs.count <= 1 else { return }
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let loaded = CubeLUTParser.loadBundledLUTs()
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.bundledLUTs = loaded
                if let targetName = self.monitoring.activeLUTName,
                   let match = loaded.first(where: { $0.name == targetName }) {
                    self.activeLUT = match
                    self.hardware.viewfinderRenderer?.updateMonitoring(self.monitoring, lut: match)
                }
            }
        }
    }

    func selectBundledLUT(_ lut: ParsedCubeLUT) {
        activeLUT = lut
        monitoring.activeLUTName = lut.name
        updateMonitoring(monitoring)
        statusMessage = "Loaded LUT: \(lut.name)"
    }

    func importCubeLUT(from url: URL) {
        let accessing = url.startAccessingSecurityScopedResource()
        defer {
            if accessing { url.stopAccessingSecurityScopedResource() }
        }
        do {
            let contents = try String(contentsOf: url, encoding: .utf8)
            let name = url.deletingPathExtension().lastPathComponent
            let lut = try CubeLUTParser.parse(contents: contents, name: name)
            activeLUT = lut
            monitoring.activeLUTName = lut.name
            updateMonitoring(monitoring)
            statusMessage = "Loaded LUT: \(lut.name)"
        } catch {
            errorMessage = "Failed to load .cube LUT: \(error.localizedDescription)"
        }
    }

    // MARK: - Stage 4 Persistence & Inactivity Reset

    private func restoreRetainedPreferences() {
        let retained = persistence.loadRetainedPreferences()
        photoFormatKind = retained.photoFormatKind
        photoResolution = retained.photoResolution
        videoCodecPreset = retained.videoCodecPreset
        videoFrameRate = retained.videoFrameRate
        flashMode = retained.flashMode
        macroMode = retained.macroMode
        monitoring = retained.monitoring

        var banks = ShootingPreset.factoryDefaults
        for (rawKey, preset) in retained.presetBanks {
            if let bankID = PresetBankID(rawValue: rawKey) {
                banks[bankID] = preset
            }
        }
        presetBanks = banks

        if retained.captureMode == .video {
            captureFormat = (retained.videoCodecPreset == .proRes422HQ || retained.videoCodecPreset == .proResRAW)
                ? .video4KProRes
                : .video4KHEVC
        } else {
            switch retained.photoFormatKind {
            case .heif:
                captureFormat = .heif
            case .proRAW, .p0RAW, .rawPlusHEIF:
                captureFormat = retained.photoResolution == .mp48 ? .proRAW48 : .proRAW12
            }
        }

        if let lutName = retained.monitoring.activeLUTName {
            if lutName == CubeLUTParser.builtInRec709LUT().name {
                activeLUT = CubeLUTParser.builtInRec709LUT()
            }
        }
        hardware.viewfinderRenderer?.updateMonitoring(monitoring, lut: activeLUT)

        // Ephemeral state (exposure & zoom) always starts at normal defaults if inactive >= 5 min
        if persistence.shouldResetEphemeralState() {
            exposure = ExposureSettings()
            selectedLens = .wide24
            displayZoomFactor = 1.0
        }
    }

    func saveRetainedPreferences() {
        var encodedBanks: [String: ShootingPreset] = [:]
        for (bankID, preset) in presetBanks {
            encodedBanks[bankID.rawValue] = preset
        }
        let prefs = RetainedCameraPreferences(
            captureMode: captureFormat.mode,
            photoFormatKind: photoFormatKind,
            photoResolution: photoResolution,
            videoCodecPreset: videoCodecPreset,
            videoFrameRate: videoFrameRate,
            flashMode: flashMode,
            macroMode: macroMode,
            monitoring: monitoring,
            presetBanks: encodedBanks
        )
        persistence.saveRetainedPreferences(prefs)
    }

    func clearViewfinderFrame() {
        hardware.viewfinderRenderer?.clearFrame()
    }

    func recordBackgroundTimestamp() {
        persistence.recordBackgroundTimestamp()
        restoreBrightnessIfNeeded()
    }

    func handleForegroundReturn() {
        if persistence.shouldResetEphemeralState() {
            exposure = ExposureSettings()
            selectedLens = .wide24
            displayZoomFactor = 1.0
            cameraPosition = .back
            activePresetBank = nil
            activeISOCeiling = nil
            antiShakeShutterEnabled = false
            activeShutterFloorSeconds = nil
            focusPoint = nil
            exposurePoint = nil
            isSplitReticle = false
            reconfigureActiveDevice()
        }
        if astro.isBlackoutEnabled {
            applyAstroBrightness()
        }
    }

    // MARK: - Stage 4 Custom Shooting Banks (C1 / C2 / C3)

    func recallPreset(_ bank: PresetBankID) {
        if activePresetBank == bank {
            clearActivePreset(named: bank)
            return
        }
        guard let preset = presetBanks[bank] else { return }
        activePresetBank = bank
        activeISOCeiling = preset.isoCeiling
        antiShakeShutterEnabled = preset.antiShakeShutter
        activeShutterFloorSeconds = preset.shutterFloorSeconds

        cameraPosition = .back
        selectedLens = preset.selectedLens
        displayZoomFactor = Self.displayZoom(for: preset.selectedLens)
        macroMode = preset.macroMode

        photoFormatKind = preset.photoFormatKind
        photoResolution = preset.photoResolution
        videoCodecPreset = preset.videoCodecPreset
        videoFrameRate = preset.videoFrameRate

        if preset.captureMode == .video {
            selectCaptureFormat((preset.videoCodecPreset == .proRes422HQ || preset.videoCodecPreset == .proResRAW) ? .video4KProRes : .video4KHEVC)
        } else {
            selectPhotoFormat(preset.photoFormatKind)
        }

        var nextExp = preset.exposure
        if let ceiling = preset.isoCeiling {
            nextExp.iso = min(nextExp.iso, ceiling)
        }
        if let floor = preset.shutterFloorSeconds,
           case .seconds(let s) = nextExp.shutterSpeed,
           s > floor {
            nextExp.shutterSpeed = .seconds(floor)
        }
        updateExposure(nextExp)

        // Apply monitoring & LUT
        if let lutName = preset.monitoring.activeLUTName {
            if let match = bundledLUTs.first(where: { $0.name == lutName }) {
                activeLUT = match
            } else if lutName == CubeLUTParser.builtInRec709LUT().name {
                activeLUT = CubeLUTParser.builtInRec709LUT()
            }
        } else {
            activeLUT = nil
        }
        setColorProfile(preset.monitoring.colorProfile)
        updateMonitoring(preset.monitoring)
        reconfigureActiveDevice()
        saveRetainedPreferences()
        HapticsManager.shared.detent()
        statusMessage = "\(bank.rawValue): \(preset.name)"
    }

    func saveCurrentToPreset(_ bank: PresetBankID) {
        let existingName = presetBanks[bank]?.name ?? bank.defaultTitle
        let snapshot = ShootingPreset(
            id: bank,
            name: existingName,
            captureMode: captureFormat.mode,
            photoFormatKind: photoFormatKind,
            photoResolution: photoResolution,
            videoCodecPreset: videoCodecPreset,
            videoFrameRate: videoFrameRate,
            exposure: exposure,
            isoCeiling: activeISOCeiling,
            antiShakeShutter: antiShakeShutterEnabled,
            shutterFloorSeconds: activeShutterFloorSeconds,
            selectedLens: selectedLens,
            macroMode: macroMode,
            monitoring: monitoring
        )
        presetBanks[bank] = snapshot
        activePresetBank = bank
        saveRetainedPreferences()
        HapticsManager.shared.detent()
        statusMessage = "Saved current settings to \(bank.rawValue)"
    }

    func resetPresetToDefault(_ bank: PresetBankID) {
        presetBanks[bank] = ShootingPreset.factoryDefault(for: bank)
        saveRetainedPreferences()
        if activePresetBank == bank {
            clearActivePreset(named: bank)
        }
    }

    func clearActivePreset(named bank: PresetBankID? = nil) {
        activePresetBank = nil
        activeISOCeiling = nil
        antiShakeShutterEnabled = false
        activeShutterFloorSeconds = nil

        cameraPosition = .back
        selectedLens = .wide24
        displayZoomFactor = 1.0
        macroMode = .auto

        photoFormatKind = .heif
        photoResolution = .mp12
        selectCaptureFormat(.heif)

        updateExposure(ExposureSettings())

        activeLUT = nil
        let defaultMonitoring = MonitoringSettings()
        setColorProfile(defaultMonitoring.colorProfile)
        updateMonitoring(defaultMonitoring)
        reconfigureActiveDevice()
        saveRetainedPreferences()
        HapticsManager.shared.detent()
        if let bank {
            statusMessage = "\(bank.rawValue) off · Defaults restored"
        } else {
            statusMessage = "Defaults restored"
        }
    }

    // MARK: - Stage 4 True Blackout / Astrophotography Mode & Intervalometer

    func toggleAstroBlackout() {
        astro.isBlackoutEnabled.toggle()
        HapticsManager.shared.detent()
        if astro.isBlackoutEnabled {
            applyAstroBrightness()
            statusMessage = "Astro Blackout Mode ON"
        } else {
            restoreBrightnessIfNeeded()
            setFocusLoupe(active: false)
            stopIntervalometer()
            statusMessage = "Astro Blackout Mode OFF"
        }
    }

    func engageInfinityFocusLoupe() {
        var updated = exposure
        updated.isManualFocus = true
        updated.focusPosition = 1.0
        updateExposure(updated)
        setFocusLoupe(active: true, zoom: 4.0)
        HapticsManager.shared.detent()
        statusMessage = "4x Infinity Focus Loupe"
    }

    func startIntervalometer() {
        guard !isIntervalometerRunning else { return }
        isIntervalometerRunning = true
        intervalometerShotCount = 0
        triggerIntervalShot()

        intervalometerTimer?.invalidate()
        intervalometerTimer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.isIntervalometerRunning else { return }
                let remaining = self.nextIntervalShotTimestamp - CFAbsoluteTimeGetCurrent()
                if remaining <= 0 {
                    if self.astro.totalShots > 0 && self.intervalometerShotCount >= self.astro.totalShots {
                        self.stopIntervalometer()
                        self.statusMessage = "Intervalometer complete (\(self.intervalometerShotCount) shots)"
                    } else {
                        self.triggerIntervalShot()
                    }
                } else {
                    self.intervalometerCountdownSeconds = remaining
                }
            }
        }
    }

    func stopIntervalometer() {
        intervalometerTimer?.invalidate()
        intervalometerTimer = nil
        isIntervalometerRunning = false
        intervalometerCountdownSeconds = 0
    }

    private func triggerIntervalShot() {
        intervalometerShotCount += 1
        nextIntervalShotTimestamp = CFAbsoluteTimeGetCurrent() + astro.intervalSeconds
        intervalometerCountdownSeconds = astro.intervalSeconds
        capturePhoto()
        HapticsManager.shared.tick()
    }

    private func applyAstroBrightness() {
        if savedScreenBrightness == nil {
            savedScreenBrightness = UIScreen.main.brightness
        }
        UIScreen.main.brightness = 0.0
    }

    private func restoreBrightnessIfNeeded() {
        if let saved = savedScreenBrightness {
            UIScreen.main.brightness = saved
            savedScreenBrightness = nil
        }
    }

    func clearLUT() {
        activeLUT = nil
        monitoring.activeLUTName = nil
        updateMonitoring(monitoring)
    }

    // MARK: - 4K HEVC / ProRes Video Recording

    func toggleVideoRecording() {
        let hw = hardware
        HapticsManager.shared.recordToggle()

        if isRecordingVideo {
            hw.sessionQueue.async {
                hw.movieOutput.stopRecording()
            }
            return
        }

        let preset = videoCodecPreset
        let stealth = stealthOrientationLock
        let captureAngle = orientationObserver.captureVideoRotationAngle(isFrontCamera: cameraPosition == .front)
        let externalFolder = externalStorage.isReadyForExternalWrite ? externalStorage.externalFolderURL : nil
        let lensMetaLabel = monitoring.customLensLabel.isEmpty
            ? (monitoring.anamorphicDesqueeze == .none ? nil : "Anamorphic \(monitoring.anamorphicDesqueeze.rawValue)")
            : monitoring.customLensLabel

        hw.sessionQueue.async { [weak self] in
            guard let self else { return }
            Self.attachAudioInputAndMeterOutput(to: hw, delegate: self)

            if let connection = hw.movieOutput.connection(with: .video) {
                let desiredCodec = preset.avCodec
                let availableCodecs = hw.movieOutput.availableVideoCodecTypes
                let chosenCodec = availableCodecs.contains(desiredCodec) ? desiredCodec : .hevc
                hw.movieOutput.setOutputSettings([AVVideoCodecKey: chosenCodec], for: connection)
                let targetAngle: CGFloat = stealth ? 0 : captureAngle
                if connection.isVideoRotationAngleSupported(targetAngle) {
                    connection.videoRotationAngle = targetAngle
                }
                Self.applyVideoStabilization(to: connection, device: hw.videoInput?.device, isPreview: false)
            }

            if let lensMetaLabel {
                let item = AVMutableMetadataItem()
                item.keySpace = .quickTimeMetadata
                item.key = AVMetadataKey(rawValue: "com.apple.quicktime.camera.lens_model") as (NSCopying & NSObjectProtocol)
                item.value = lensMetaLabel as (NSCopying & NSObjectProtocol)
                hw.movieOutput.metadata = [item]
            } else {
                hw.movieOutput.metadata = []
            }

            let destinationURL: URL
            if let externalFolder {
                destinationURL = ExternalStorageService.makeCaptureURL(in: externalFolder, prefix: "VulpesCam", ext: "mov")
            } else {
                destinationURL = FileManager.default.temporaryDirectory
                    .appendingPathComponent("VulpesCam-\(UUID().uuidString)")
                    .appendingPathExtension("mov")
            }

            hw.movieOutput.startRecording(to: destinationURL, recordingDelegate: self)
            Task { @MainActor [weak self] in
                self?.isRecordingVideo = true
                self?.recordingStartTimestamp = CFAbsoluteTimeGetCurrent()
                self?.statusMessage = "Recording \(preset.shortLabel)..."
            }
        }
    }
}

// MARK: - AVCaptureVideoDataOutputSampleBufferDelegate & Audio SampleBufferDelegate

extension CameraEngine: AVCaptureVideoDataOutputSampleBufferDelegate, AVCaptureAudioDataOutputSampleBufferDelegate {
    nonisolated func captureOutput(
        _ output: AVCaptureOutput,
        didOutput sampleBuffer: CMSampleBuffer,
        from connection: AVCaptureConnection
    ) {
        if output is AVCaptureAudioDataOutput {
            audioMonitor.processAudioSampleBuffer(sampleBuffer)
            return
        }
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
        let thumb = Self.generateVideoThumbnail(for: outputFileURL)
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.isRecordingVideo = false
            self.recordingStartTimestamp = nil
            if let thumb {
                self.lastCapturedThumbnail = thumb
                self.lastCapturedImage = thumb
                self.lastCapturedSummary = "\(self.videoCodecPreset.shortLabel) • \(self.videoFrameRate.label)fps"
            }
            if let error {
                self.errorMessage = "Video recording failed: \(error.localizedDescription)"
                return
            }

            var finalVideoURL = outputFileURL
            if self.monitoring.lutApplicationMode == .bakeIntoCapture,
               (self.activeLUT != nil || self.monitoring.halationEnabled || self.monitoring.filmGrainEnabled) {
                self.statusMessage = "Baking film look..."
                do {
                    finalVideoURL = try await VideoLookBaker.bakeLook(
                        onto: outputFileURL,
                        lut: self.activeLUT,
                        halation: self.monitoring.halationEnabled,
                        grain: self.monitoring.filmGrainEnabled
                    )
                } catch {
                    self.errorMessage = error.localizedDescription
                }
            }

            if self.externalStorage.isReadyForExternalWrite,
               let folder = self.externalStorage.externalFolderURL {
                if !finalVideoURL.path.hasPrefix(folder.path) {
                    let extDest = ExternalStorageService.makeCaptureURL(in: folder, prefix: "VulpesCam", ext: "mov")
                    try? FileManager.default.moveItem(at: finalVideoURL, to: extDest)
                }
                self.statusMessage = "Saved \(self.videoCodecPreset.shortLabel) to \(self.externalStorage.destinationName)"
                return
            }

            do {
                try await self.photoLibraryService.saveVideo(at: finalVideoURL)
                self.statusMessage = "Saved \(self.videoCodecPreset.shortLabel) to Photos"
            } catch {
                self.errorMessage = error.localizedDescription
            }
        }
    }

    private nonisolated static func generateVideoThumbnail(for url: URL) -> UIImage? {
        let asset = AVURLAsset(url: url)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 160, height: 160)
        guard let cgImage = try? generator.copyCGImage(at: .zero, actualTime: nil) else { return nil }
        return UIImage(cgImage: cgImage)
    }
    // MARK: - QR Code Scanning

    func dismissDetectedQRCode() {
        qrExpirationTask?.cancel()
        qrExpirationTask = nil
        detectedQRCode = nil
    }

    private func handleDetectedQRString(_ raw: String) {
        guard !captureFormat.isVideo, !astro.isBlackoutEnabled else {
            if detectedQRCode != nil {
                dismissDetectedQRCode()
            }
            return
        }

        let payload = QRCodePayload(rawString: raw)
        if detectedQRCode != payload {
            detectedQRCode = payload
        }

        qrExpirationTask?.cancel()
        qrExpirationTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            guard !Task.isCancelled else { return }
            self?.detectedQRCode = nil
        }
    }
}

// MARK: - AVCaptureMetadataOutputObjectsDelegate

extension CameraEngine: AVCaptureMetadataOutputObjectsDelegate {
    nonisolated func metadataOutput(
        _ output: AVCaptureMetadataOutput,
        didOutput metadataObjects: [AVMetadataObject],
        from connection: AVCaptureConnection
    ) {
        guard let qrObject = metadataObjects.first(where: { $0.type == .qr }) as? AVMetadataMachineReadableCodeObject,
              let raw = qrObject.stringValue,
              !raw.isEmpty else {
            return
        }
        Task { @MainActor [weak self] in
            self?.handleDetectedQRString(raw)
        }
    }
}

// MARK: - PhotoCaptureCoordinator

private final class PhotoCaptureCoordinator: NSObject, AVCapturePhotoCaptureDelegate, @unchecked Sendable {
    struct Payload: Sendable {
        let primaryData: Data
        let alternateData: Data?
    }

    private let isRAW: Bool
    private let onWillCapture: @Sendable () -> Void
    private let onComplete: @Sendable (Result<Payload, Error>) async -> Void

    private var rawData: Data?
    private var processedData: Data?

    init(
        isRAW: Bool,
        onWillCapture: @escaping @Sendable () -> Void,
        onComplete: @escaping @Sendable (Result<Payload, Error>) async -> Void
    ) {
        self.isRAW = isRAW
        self.onWillCapture = onWillCapture
        self.onComplete = onComplete
    }

    func photoOutput(
        _ output: AVCapturePhotoOutput,
        willCapturePhotoFor resolvedSettings: AVCaptureResolvedPhotoSettings
    ) {
        onWillCapture()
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
