import AVFoundation
import AVKit
import LockedCameraCapture
import Photos
import SwiftUI

/// Lightweight, offline-safe Lock Screen camera experience.
/// Uses `AVCaptureVideoPreviewLayer` + `AVCaptureEventInteraction` for instant capture
/// while the device is locked, saving directly to Apple Photos.
struct LockedCameraView: View {
    let session: LockedCameraCaptureSession
    @StateObject private var controller = LockedCameraController()

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            LockedPreviewLayerView(captureSession: controller.captureSession) {
                controller.capturePhoto()
            }
            .ignoresSafeArea()

            // Required by iOS LockedCameraCapture to handle hardware shutter / Camera Control
            HardwareShutterView {
                controller.capturePhoto()
            }
            .ignoresSafeArea()
            .allowsHitTesting(false)

            VStack {
                HStack {
                    Button {
                        controller.cycleFlash()
                    } label: {
                        Image(systemName: controller.flashSymbol)
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundColor(controller.flashMode == .on ? .yellow : .white)
                            .frame(width: 40, height: 40)
                            .background(Color.black.opacity(0.6))
                            .clipShape(Circle())
                    }

                    Spacer()

                    Button {
                        Task {
                            let activity = NSUserActivity(activityType: "com.vulpes.vulpescam.open")
                            try? await session.openApplication(for: activity)
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "arrow.up.forward.app")
                                .font(.system(size: 12, weight: .semibold))
                            Text("FULL APP")
                                .font(.system(size: 11, weight: .bold, design: .monospaced))
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(Color.black.opacity(0.65))
                        .foregroundColor(.yellow)
                        .clipShape(Capsule())
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 10)

                if let status = controller.statusMessage {
                    Text(status)
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .foregroundColor(.yellow)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(Color.black.opacity(0.7))
                        .clipShape(Capsule())
                }

                Spacer()

                // Lens Switcher
                if !controller.isFront {
                    HStack(spacing: 8) {
                        ForEach(LockedLens.allCases) { lens in
                            Button {
                                controller.selectLens(lens)
                            } label: {
                                Text(lens.rawValue)
                                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6)
                                    .background(controller.selectedLens == lens ? Color.yellow : Color.black.opacity(0.65))
                                    .foregroundColor(controller.selectedLens == lens ? .black : .white)
                                    .clipShape(Capsule())
                            }
                        }
                    }
                    .padding(.bottom, 8)
                }

                // Shutter & Flip Row
                HStack {
                    Spacer().frame(width: 46)
                    Spacer()

                    Button {
                        controller.capturePhoto()
                    } label: {
                        ZStack {
                            Circle()
                                .strokeBorder(Color.white, lineWidth: 3)
                                .frame(width: 72, height: 72)
                            Circle()
                                .fill(Color.white)
                                .frame(width: 58, height: 58)
                        }
                    }

                    Spacer()

                    Button {
                        controller.toggleCamera()
                    } label: {
                        Image(systemName: "arrow.triangle.2.circlepath.camera")
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundColor(.white)
                            .frame(width: 46, height: 46)
                            .background(Color.black.opacity(0.65))
                            .clipShape(Circle())
                    }
                }
                .padding(.horizontal, 28)
                .padding(.bottom, 20)
            }
        }
        .onAppear { controller.start() }
        .onDisappear { controller.stop() }
        .preferredColorScheme(.dark)
    }
}

private enum LockedLens: String, CaseIterable, Identifiable {
    case ultraWide = "0.5x"
    case wide = "1x"
    case crop2x = "2x"
    case tele5x = "5x"

    var id: String { rawValue }
}

private final class LockedSessionHolder: @unchecked Sendable {
    let session = AVCaptureSession()
    let queue = DispatchQueue(label: "com.vulpescam.locked.session", qos: .userInitiated)
    var videoInput: AVCaptureDeviceInput?
    let photoOutput = AVCapturePhotoOutput()
    var configured = false
}

@MainActor
private final class LockedCameraController: NSObject, ObservableObject {
    @Published var selectedLens: LockedLens = .wide
    @Published var flashMode: AVCaptureDevice.FlashMode = .auto
    @Published var isFront = false
    @Published var statusMessage: String?

    private let holder = LockedSessionHolder()
    private var activeDelegates: [Int64: LockedPhotoDelegate] = [:]

    var captureSession: AVCaptureSession { holder.session }

    var flashSymbol: String {
        switch flashMode {
        case .auto: return "bolt.badge.a.fill"
        case .on: return "bolt.fill"
        case .off: return "bolt.slash.fill"
        @unknown default: return "bolt.badge.a.fill"
        }
    }

    func start() {
        let h = holder
        let lens = selectedLens
        let front = isFront
        h.queue.async {
            if !h.configured {
                h.session.beginConfiguration()
                h.session.sessionPreset = .photo
                if let (device, zoom) = Self.resolveDevice(lens: lens, isFront: front),
                   let input = try? AVCaptureDeviceInput(device: device),
                   h.session.canAddInput(input) {
                    h.session.addInput(input)
                    h.videoInput = input
                    Self.applyZoom(zoom, to: device)
                }
                if h.session.canAddOutput(h.photoOutput) {
                    h.session.addOutput(h.photoOutput)
                }
                h.session.commitConfiguration()
                h.configured = true
            }
            if !h.session.isRunning {
                h.session.startRunning()
            }
        }
    }

    func stop() {
        let h = holder
        h.queue.async {
            if h.session.isRunning {
                h.session.stopRunning()
            }
        }
    }

    func selectLens(_ lens: LockedLens) {
        selectedLens = lens
        reconfigure()
    }

    func toggleCamera() {
        isFront.toggle()
        reconfigure()
    }

    func cycleFlash() {
        switch flashMode {
        case .auto: flashMode = .on
        case .on: flashMode = .off
        case .off: flashMode = .auto
        @unknown default: flashMode = .auto
        }
    }

    func capturePhoto() {
        let h = holder
        let flash = flashMode
        h.queue.async { [weak self] in
            let codec: AVVideoCodecType = h.photoOutput.availablePhotoCodecTypes.contains(.hevc) ? .hevc : .jpeg
            let settings = AVCapturePhotoSettings(format: [AVVideoCodecKey: codec])
            if h.photoOutput.supportedFlashModes.contains(flash) {
                settings.flashMode = flash
            }
            let id = settings.uniqueID
            let delegate = LockedPhotoDelegate { [weak self] data in
                Task { @MainActor [weak self] in
                    self?.activeDelegates.removeValue(forKey: id)
                    guard let data else { return }
                    await self?.saveToPhotos(data)
                }
            }
            Task { @MainActor [weak self] in
                self?.activeDelegates[id] = delegate
            }
            h.photoOutput.capturePhoto(with: settings, delegate: delegate)
        }
    }

    private func saveToPhotos(_ data: Data) async {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else {
            statusMessage = "Photos access denied"
            return
        }
        do {
            try await Self.writePhotoData(data)
            statusMessage = "Saved"
        } catch {
            statusMessage = "Save failed"
        }
    }

    private nonisolated static func writePhotoData(_ data: Data) async throws {
        try await PHPhotoLibrary.shared().performChanges {
            let req = PHAssetCreationRequest.forAsset()
            req.addResource(with: .photo, data: data, options: nil)
        }
    }

    private func reconfigure() {
        let h = holder
        let lens = selectedLens
        let front = isFront
        h.queue.async {
            guard h.configured, let (device, zoom) = Self.resolveDevice(lens: lens, isFront: front) else { return }
            if h.videoInput?.device.uniqueID != device.uniqueID {
                h.session.beginConfiguration()
                if let old = h.videoInput { h.session.removeInput(old) }
                if let input = try? AVCaptureDeviceInput(device: device), h.session.canAddInput(input) {
                    h.session.addInput(input)
                    h.videoInput = input
                }
                h.session.commitConfiguration()
            }
            Self.applyZoom(zoom, to: device)
        }
    }

    private nonisolated static func resolveDevice(lens: LockedLens, isFront: Bool) -> (AVCaptureDevice, CGFloat)? {
        if isFront {
            let dev = AVCaptureDevice.default(.builtInTrueDepthCamera, for: .video, position: .front)
                ?? AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .front)
            return dev.map { ($0, 1.0) }
        }
        switch lens {
        case .ultraWide:
            if let uw = AVCaptureDevice.default(.builtInUltraWideCamera, for: .video, position: .back) {
                return (uw, 1.0)
            }
        case .wide:
            if let w = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back) {
                return (w, 1.0)
            }
        case .crop2x:
            if let w = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back) {
                return (w, 2.0)
            }
        case .tele5x:
            if let t = AVCaptureDevice.default(.builtInTelephotoCamera, for: .video, position: .back) {
                return (t, 1.0)
            }
        }
        return AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back).map { ($0, 1.0) }
    }

    private nonisolated static func applyZoom(_ zoom: CGFloat, to device: AVCaptureDevice) {
        try? device.lockForConfiguration()
        device.videoZoomFactor = min(max(zoom, device.minAvailableVideoZoomFactor), min(device.activeFormat.videoMaxZoomFactor, 10.0))
        device.unlockForConfiguration()
    }
}

private final class LockedPhotoDelegate: NSObject, AVCapturePhotoCaptureDelegate, @unchecked Sendable {
    private let onFinish: @Sendable (Data?) -> Void

    init(onFinish: @escaping @Sendable (Data?) -> Void) {
        self.onFinish = onFinish
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        onFinish(error == nil ? photo.fileDataRepresentation() : nil)
    }
}

private struct LockedPreviewLayerView: UIViewRepresentable {
    let captureSession: AVCaptureSession
    let onHardwareShutter: () -> Void

    func makeUIView(context: Context) -> PreviewUIView {
        let view = PreviewUIView()
        view.previewLayer.session = captureSession
        view.previewLayer.videoGravity = .resizeAspectFill
        if #available(iOS 17.2, *) {
            let interaction = AVCaptureEventInteraction { event in
                if event.phase == .began {
                    Task { @MainActor in
                        onHardwareShutter()
                    }
                }
            }
            view.addInteraction(interaction)
        }
        return view
    }

    func updateUIView(_ uiView: PreviewUIView, context: Context) {}

    final class PreviewUIView: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var previewLayer: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
    }
}
