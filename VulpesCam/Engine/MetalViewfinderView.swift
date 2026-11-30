import CoreImage
import MetalKit
import SwiftUI

/// Thread-safe, low-latency Metal renderer for live `CVPixelBuffer` camera frames.
/// Uses `MTKView` + `CIContext(mtlDevice:)` with explicit frame-driven drawing
/// (`isPaused = true`, `enableSetNeedsDisplay = false`) to minimize cold-start latency.
final class MetalViewfinderRenderer: NSObject, MTKViewDelegate, @unchecked Sendable {
    private let device: MTLDevice
    private let commandQueue: MTLCommandQueue
    private let ciContext: CIContext
    private let colorSpace = CGColorSpaceCreateDeviceRGB()

    private let frameLock = NSLock()
    private var latestPixelBuffer: CVPixelBuffer?
    private weak var mtkView: MTKView?
    private var onFirstFrameRendered: (() -> Void)?
    private var hasRenderedFirstFrame = false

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
        frameLock.unlock()

        Task { @MainActor [weak self] in
            self?.mtkView?.draw()
        }
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {
        // Aspect-fill transform is computed per draw pass from current drawableSize.
    }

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

        // Aspect-fill scaling centered in the MTKView drawable.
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
