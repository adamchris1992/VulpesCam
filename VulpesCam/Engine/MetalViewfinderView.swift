import CoreImage
import MetalKit
import SwiftUI

/// Normalized 32-bin RGB histogram data for the live viewfinder.
struct RGBHistogramData: Equatable, Sendable {
    static let binCount = 32
    static let empty = RGBHistogramData(
        red: Array(repeating: 0, count: binCount),
        green: Array(repeating: 0, count: binCount),
        blue: Array(repeating: 0, count: binCount)
    )

    let red: [Float]
    let green: [Float]
    let blue: [Float]
}

/// Thread-safe, low-latency Metal renderer for live `CVPixelBuffer` camera frames.
/// Also computes a throttled 32-bin RGB histogram and a 2x/4x Focus Loupe CGImage crop.
final class MetalViewfinderRenderer: NSObject, MTKViewDelegate, @unchecked Sendable {
    private let device: MTLDevice
    private let commandQueue: MTLCommandQueue
    private let ciContext: CIContext

    private let frameLock = NSLock()
    private var latestPixelBuffer: CVPixelBuffer?
    private weak var mtkView: MTKView?
    private var onFirstFrameRendered: (() -> Void)?
    private var hasRenderedFirstFrame = false

    // Telemetry callbacks (throttled on background queue)
    private var lastHistogramTime: CFAbsoluteTime = 0
    private var lastLoupeTime: CFAbsoluteTime = 0
    var onHistogramUpdate: (@Sendable (RGBHistogramData) -> Void)?
    var onFocusLoupeUpdate: (@Sendable (CGImage?) -> Void)?

    private var loupeEnabled = false
    private var loupeZoom: CGFloat = 2.0
    private var loupeFocusPoint = CGPoint(x: 0.5, y: 0.5)

    init?(onFirstFrameRendered: (() -> Void)? = nil) {
        guard let device = MTLCreateSystemDefaultDevice(),
              let commandQueue = device.makeCommandQueue() else {
            return nil
        }
        self.device = device
        self.commandQueue = commandQueue
        self.ciContext = CIContext(
            mtlDevice: device,
            options: [
                .cacheIntermediates: false,
                .priorityRequestLow: false
            ]
        )
        self.onFirstFrameRendered = onFirstFrameRendered
        super.init()
    }

    func setFocusLoupe(enabled: Bool, zoom: CGFloat = 2.0, normalizedPoint: CGPoint = CGPoint(x: 0.5, y: 0.5)) {
        frameLock.lock()
        loupeEnabled = enabled
        loupeZoom = zoom
        loupeFocusPoint = normalizedPoint
        frameLock.unlock()

        if !enabled {
            onFocusLoupeUpdate?(nil)
        }
    }

    @MainActor
    func attach(to view: MTKView) {
        view.device = device
        view.delegate = self
        view.framebufferOnly = false
        view.isPaused = true
        view.enableSetNeedsDisplay = false
        view.colorPixelFormat = .bgra8Unorm
        view.contentMode = .scaleAspectFill
        view.backgroundColor = .black
        self.mtkView = view
    }

    /// Enqueues a new camera frame and triggers an immediate Metal draw pass.
    func updateFrame(_ pixelBuffer: CVPixelBuffer) {
        frameLock.lock()
        latestPixelBuffer = pixelBuffer
        let now = CFAbsoluteTimeGetCurrent()
        let shouldComputeHistogram = (now - lastHistogramTime) >= 0.1
        if shouldComputeHistogram {
            lastHistogramTime = now
        }
        let computeLoupe = loupeEnabled && (now - lastLoupeTime) >= 0.05
        if computeLoupe {
            lastLoupeTime = now
        }
        let targetZoom = loupeZoom
        let targetPoint = loupeFocusPoint
        frameLock.unlock()

        Task { @MainActor [weak self] in
            self?.mtkView?.draw()
        }

        if shouldComputeHistogram, let histCallback = onHistogramUpdate {
            let histogram = Self.computeRGBHistogram(from: pixelBuffer)
            histCallback(histogram)
        }

        if computeLoupe, let loupeCallback = onFocusLoupeUpdate {
            let cgImage = renderFocusLoupe(from: pixelBuffer, zoom: targetZoom, normalizedPoint: targetPoint)
            loupeCallback(cgImage)
        }
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    func draw(in view: MTKView) {
        frameLock.lock()
        let pixelBuffer = latestPixelBuffer
        frameLock.unlock()

        guard let pixelBuffer,
              let drawable = view.currentDrawable,
              let commandBuffer = commandQueue.makeCommandBuffer() else {
            return
        }

        let drawableSize = view.drawableSize
        guard drawableSize.width > 0, drawableSize.height > 0 else { return }

        let image = CIImage(cvPixelBuffer: pixelBuffer)
        let imageExtent = image.extent
        guard imageExtent.width > 0, imageExtent.height > 0 else { return }

        let scaleX = drawableSize.width / imageExtent.width
        let scaleY = drawableSize.height / imageExtent.height
        let scale = max(scaleX, scaleY)

        let scaledWidth = imageExtent.width * scale
        let scaledHeight = imageExtent.height * scale
        let tx = (drawableSize.width - scaledWidth) * 0.5 - imageExtent.origin.x * scale
        let ty = (drawableSize.height - scaledHeight) * 0.5 - imageExtent.origin.y * scale

        let transformed = image.transformed(
            by: CGAffineTransform(scaleX: scale, y: scale).translatedBy(x: tx / scale, y: ty / scale)
        )

        let destination = CIRenderDestination(
            width: Int(drawableSize.width),
            height: Int(drawableSize.height),
            pixelFormat: view.colorPixelFormat,
            commandBuffer: commandBuffer,
            mtlTextureProvider: { drawable.texture }
        )

        do {
            try ciContext.startTask(toRender: transformed, from: CGRect(origin: .zero, size: drawableSize), to: destination, at: .zero)
        } catch {
            return
        }

        commandBuffer.present(drawable)
        commandBuffer.commit()

        if !hasRenderedFirstFrame {
            hasRenderedFirstFrame = true
            let callback = onFirstFrameRendered
            onFirstFrameRendered = nil
            DispatchQueue.main.async {
                callback?()
            }
        }
    }

    private func renderFocusLoupe(
        from pixelBuffer: CVPixelBuffer,
        zoom: CGFloat,
        normalizedPoint: CGPoint
    ) -> CGImage? {
        let image = CIImage(cvPixelBuffer: pixelBuffer)
        let extent = image.extent
        guard extent.width > 0, extent.height > 0 else { return nil }

        let clampedZoom = max(zoom, 1.5)
        let cropSize = min(extent.width, extent.height) / (clampedZoom * 1.4)
        let centerX = extent.origin.x + normalizedPoint.x * extent.width
        // CoreImage origin is bottom-left while SwiftUI normalized point is top-left
        let centerY = extent.origin.y + (1.0 - normalizedPoint.y) * extent.height

        let cropRect = CGRect(
            x: min(max(centerX - cropSize * 0.5, extent.minX), extent.maxX - cropSize),
            y: min(max(centerY - cropSize * 0.5, extent.minY), extent.maxY - cropSize),
            width: cropSize,
            height: cropSize
        )

        return ciContext.createCGImage(image, from: cropRect)
    }

    private static func computeRGBHistogram(from pixelBuffer: CVPixelBuffer) -> RGBHistogramData {
        CVPixelBufferLockBaseAddress(pixelBuffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, .readOnly) }

        guard let baseAddress = CVPixelBufferGetBaseAddress(pixelBuffer) else {
            return .empty
        }

        let width = CVPixelBufferGetWidth(pixelBuffer)
        let height = CVPixelBufferGetHeight(pixelBuffer)
        let bytesPerRow = CVPixelBufferGetBytesPerRow(pixelBuffer)
        let ptr = baseAddress.assumingMemoryBound(to: UInt8.self)

        let bins = RGBHistogramData.binCount
        var rBins = [Int](repeating: 0, count: bins)
        var gBins = [Int](repeating: 0, count: bins)
        var bBins = [Int](repeating: 0, count: bins)

        let stepX = max(width / 48, 1)
        let stepY = max(height / 48, 1)
        var maxCount = 1

        var y = 0
        while y < height {
            let row = ptr + y * bytesPerRow
            var x = 0
            while x < width {
                let offset = x * 4
                let b = Int(row[offset]) >> 3
                let g = Int(row[offset + 1]) >> 3
                let r = Int(row[offset + 2]) >> 3
                bBins[b] += 1
                gBins[g] += 1
                rBins[r] += 1
                if bBins[b] > maxCount { maxCount = bBins[b] }
                if gBins[g] > maxCount { maxCount = gBins[g] }
                if rBins[r] > maxCount { maxCount = rBins[r] }
                x += stepX
            }
            y += stepY
        }

        let norm = Float(maxCount)
        return RGBHistogramData(
            red: rBins.map { Float($0) / norm },
            green: gBins.map { Float($0) / norm },
            blue: bBins.map { Float($0) / norm }
        )
    }
}

/// SwiftUI wrapper for the low-latency Metal live viewfinder.
struct MetalViewfinderView: UIViewRepresentable {
    let renderer: MetalViewfinderRenderer?

    func makeUIView(context: Context) -> MTKView {
        let view = MTKView(frame: .zero)
        renderer?.attach(to: view)
        return view
    }

    func updateUIView(_ uiView: MTKView, context: Context) {
        if uiView.delegate == nil {
            renderer?.attach(to: uiView)
        }
    }
}
