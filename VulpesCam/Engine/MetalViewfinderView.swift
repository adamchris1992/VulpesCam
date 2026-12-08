import CoreImage
import CoreImage.CIFilterBuiltins
import MetalKit
import SwiftUI
import UniformTypeIdentifiers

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

/// Uniform struct matching `MonitoringUniforms` in `VulpesShaders.metal`.
private struct MonitoringUniforms {
    var focusPeakingEnabled: UInt32
    var focusPeakingSensitivity: Float
    var peakingColor: SIMD3<Float>
    var falseColorEnabled: UInt32
    var zebrasEnabled: UInt32
    var zebraSkinThreshold: Float
    var zebraHighlightThreshold: Float
    var zebraPhase: Float
    var halationEnabled: UInt32
    var halationIntensity: Float
    var filmGrainEnabled: UInt32
    var filmGrainIntensity: Float
}

/// Thread-safe, low-latency Metal renderer for live `CVPixelBuffer` camera frames.
/// Supports real-time `.cube` 3D LUTs, anamorphic live desqueeze, Metal compute overlays
/// (Focus Peaking, False Color, Dual-Threshold Zebras, Halation, Film Grain),
/// 32-bin RGB histogram, and 2x/4x Focus Loupe crop.
final class MetalViewfinderRenderer: NSObject, MTKViewDelegate, @unchecked Sendable {
    private let device: MTLDevice
    private let commandQueue: MTLCommandQueue
    private let ciContext: CIContext
    private let computePipeline: MTLComputePipelineState?

    private let frameLock = NSLock()
    private var latestPixelBuffer: CVPixelBuffer?
    private weak var mtkView: MTKView?
    private var onFirstFrameRendered: (() -> Void)?
    private var hasRenderedFirstFrame = false

    // Offscreen texture for Metal compute post-processing
    private var intermediateTexture: MTLTexture?

    // Stage 3 live monitoring & color state
    private var monitoring = MonitoringSettings()
    private var activeLUT: ParsedCubeLUT?
    private var frameCounter: Float = 0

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
        if let library = device.makeDefaultLibrary(),
           let kernel = library.makeFunction(name: "vulpesMonitoringKernel") {
            self.computePipeline = try? device.makeComputePipelineState(function: kernel)
        } else {
            self.computePipeline = nil
        }
        self.onFirstFrameRendered = onFirstFrameRendered
        super.init()
    }

    func updateMonitoring(_ settings: MonitoringSettings, lut: ParsedCubeLUT?) {
        frameLock.lock()
        self.monitoring = settings
        self.activeLUT = lut
        frameLock.unlock()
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

    func clearFrame() {
        frameLock.lock()
        latestPixelBuffer = nil
        frameLock.unlock()

        Task { @MainActor [weak self] in
            self?.mtkView?.draw()
        }
    }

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
        let currentMonitoring = monitoring
        let currentLUT = activeLUT
        frameCounter += 0.05
        let phase = frameCounter
        frameLock.unlock()

        guard let drawable = view.currentDrawable,
              let commandBuffer = commandQueue.makeCommandBuffer() else {
            return
        }

        guard let pixelBuffer else {
            if let rpd = view.currentRenderPassDescriptor {
                rpd.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
                rpd.colorAttachments[0].loadAction = .clear
                rpd.colorAttachments[0].storeAction = .store
                if let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: rpd) {
                    encoder.endEncoding()
                }
            }
            commandBuffer.present(drawable)
            commandBuffer.commit()
            return
        }

        let drawableSize = view.drawableSize
        guard drawableSize.width > 0, drawableSize.height > 0 else { return }

        var image = CIImage(cvPixelBuffer: pixelBuffer)

        // Apply 3D LUT if loaded
        if let lut = currentLUT {
            image = Self.applyColorCube(lut, to: image)
        }

        let imageExtent = image.extent
        guard imageExtent.width > 0, imageExtent.height > 0 else { return }

        // Apply Anamorphic Live Desqueeze + Aspect-Fit Scaling (WYSIWYG full sensor FOV)
        let desqueeze = currentMonitoring.anamorphicDesqueeze.factor
        let effectiveWidth = imageExtent.width * desqueeze
        let scaleX = drawableSize.width / effectiveWidth
        let scaleY = drawableSize.height / imageExtent.height
        let scale = min(scaleX, scaleY)

        let totalScaleX = scale * desqueeze
        let totalScaleY = scale
        let scaledWidth = imageExtent.width * totalScaleX
        let scaledHeight = imageExtent.height * totalScaleY
        let tx = (drawableSize.width - scaledWidth) * 0.5 - imageExtent.origin.x * totalScaleX
        let ty = (drawableSize.height - scaledHeight) * 0.5 - imageExtent.origin.y * totalScaleY

        let transformed = image.transformed(
            by: CGAffineTransform(scaleX: totalScaleX, y: totalScaleY)
                .translatedBy(x: tx / totalScaleX, y: ty / totalScaleY)
        )

        let needsComputePass = computePipeline != nil && (
            currentMonitoring.focusPeakingEnabled ||
            currentMonitoring.falseColorEnabled ||
            currentMonitoring.zebrasEnabled ||
            currentMonitoring.halationEnabled ||
            currentMonitoring.filmGrainEnabled
        )

        if needsComputePass,
           let computePipeline,
           let intermediate = ensureIntermediateTexture(width: Int(drawableSize.width), height: Int(drawableSize.height), pixelFormat: view.colorPixelFormat) {
            let destination = CIRenderDestination(
                width: Int(drawableSize.width),
                height: Int(drawableSize.height),
                pixelFormat: view.colorPixelFormat,
                commandBuffer: commandBuffer,
                mtlTextureProvider: { intermediate }
            )
            do {
                try ciContext.startTask(toRender: transformed, from: CGRect(origin: .zero, size: drawableSize), to: destination, at: .zero)
            } catch {
                return
            }

            if let encoder = commandBuffer.makeComputeCommandEncoder() {
                var uniforms = MonitoringUniforms(
                    focusPeakingEnabled: currentMonitoring.focusPeakingEnabled ? 1 : 0,
                    focusPeakingSensitivity: currentMonitoring.focusPeakingSensitivity,
                    peakingColor: currentMonitoring.focusPeakingColor.rgb,
                    falseColorEnabled: currentMonitoring.falseColorEnabled ? 1 : 0,
                    zebrasEnabled: currentMonitoring.zebrasEnabled ? 1 : 0,
                    zebraSkinThreshold: currentMonitoring.zebraSkinThreshold,
                    zebraHighlightThreshold: currentMonitoring.zebraHighlightThreshold,
                    zebraPhase: phase,
                    halationEnabled: currentMonitoring.halationEnabled ? 1 : 0,
                    halationIntensity: currentMonitoring.halationIntensity,
                    filmGrainEnabled: currentMonitoring.filmGrainEnabled ? 1 : 0,
                    filmGrainIntensity: currentMonitoring.filmGrainIntensity
                )
                encoder.setComputePipelineState(computePipeline)
                encoder.setTexture(intermediate, index: 0)
                encoder.setTexture(drawable.texture, index: 1)
                encoder.setBytes(&uniforms, length: MemoryLayout<MonitoringUniforms>.stride, index: 0)

                let w = computePipeline.threadExecutionWidth
                let h = max(computePipeline.maxTotalThreadsPerThreadgroup / w, 1)
                let threadsPerGroup = MTLSize(width: w, height: h, depth: 1)
                let threadsPerGrid = MTLSize(width: Int(drawableSize.width), height: Int(drawableSize.height), depth: 1)
                encoder.dispatchThreads(threadsPerGrid, threadsPerThreadgroup: threadsPerGroup)
                encoder.endEncoding()
            }
        } else {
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

    private func ensureIntermediateTexture(width: Int, height: Int, pixelFormat: MTLPixelFormat) -> MTLTexture? {
        if let existing = intermediateTexture,
           existing.width == width,
           existing.height == height,
           existing.pixelFormat == pixelFormat {
            return existing
        }
        let desc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: pixelFormat,
            width: max(width, 1),
            height: max(height, 1),
            mipmapped: false
        )
        desc.usage = [.shaderRead, .shaderWrite, .renderTarget]
        let created = device.makeTexture(descriptor: desc)
        intermediateTexture = created
        return created
    }

    // MARK: - 3D LUT & Look Baking Helpers

    static func applyColorCube(_ lut: ParsedCubeLUT, to image: CIImage) -> CIImage {
        let filter = CIFilter.colorCubeWithColorSpace()
        filter.inputImage = image
        filter.cubeDimension = Float(lut.dimension)
        filter.cubeData = lut.data
        filter.colorSpace = CGColorSpace(name: CGColorSpace.sRGB)
        return filter.outputImage ?? image
    }

    /// Bakes a 3D LUT and optional film look into captured HEIF/JPEG image data.
    func bakeLookIfNeeded(
        imageData: Data,
        lut: ParsedCubeLUT?,
        halation: Bool,
        grain: Bool
    ) -> Data {
        guard lut != nil || halation || grain,
              let inputImage = CIImage(data: imageData, options: [.applyOrientationProperty: true]) else {
            return imageData
        }

        var output = inputImage
        if let lut {
            output = Self.applyColorCube(lut, to: output)
        }
        if halation {
            let bloom = CIFilter.bloom()
            bloom.inputImage = output
            bloom.intensity = 0.25
            bloom.radius = 6.0
            output = bloom.outputImage ?? output
        }
        if grain {
            let noise = CIFilter.randomGenerator().outputImage?
                .cropped(to: output.extent)
                .applyingFilter("CIColorMatrix", parameters: [
                    "inputRVector": CIVector(x: 0.03, y: 0, z: 0, w: 0),
                    "inputGVector": CIVector(x: 0, y: 0.03, z: 0, w: 0),
                    "inputBVector": CIVector(x: 0, y: 0, z: 0.03, w: 0),
                    "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 0.08)
                ])
            if let noise {
                output = noise.composited(over: output)
            }
        }

        let colorSpace = CGColorSpace(name: CGColorSpace.displayP3) ?? CGColorSpaceCreateDeviceRGB()
        return ciContext.heifRepresentation(of: output, format: .RGBA8, colorSpace: colorSpace) ?? imageData
    }

    // MARK: - Focus Loupe Crop

    private func renderFocusLoupe(from pixelBuffer: CVPixelBuffer, zoom: CGFloat, normalizedPoint: CGPoint) -> CGImage? {
        frameLock.lock()
        let currentLUT = activeLUT
        let desqueeze = monitoring.anamorphicDesqueeze.factor
        frameLock.unlock()

        var ciImage = CIImage(cvPixelBuffer: pixelBuffer)
        if let currentLUT {
            ciImage = Self.applyColorCube(currentLUT, to: ciImage)
        }
        if abs(desqueeze - 1.0) > 0.01 {
            ciImage = ciImage.transformed(by: CGAffineTransform(scaleX: desqueeze, y: 1.0))
        }

        let extent = ciImage.extent
        let cropFraction = 1.0 / max(zoom, 1.5)
        let cropW = extent.width * cropFraction
        let cropH = extent.height * cropFraction

        let centerX = extent.origin.x + normalizedPoint.x * extent.width
        let centerY = extent.origin.y + (1.0 - normalizedPoint.y) * extent.height

        let clampedX = min(max(centerX - cropW * 0.5, extent.origin.x), extent.maxX - cropW)
        let clampedY = min(max(centerY - cropH * 0.5, extent.origin.y), extent.maxY - cropH)
        let cropRect = CGRect(x: clampedX, y: clampedY, width: cropW, height: cropH)

        return ciContext.createCGImage(ciImage, from: cropRect)
    }

    // MARK: - 32-Bin RGB Histogram

    static func computeRGBHistogram(from pixelBuffer: CVPixelBuffer) -> RGBHistogramData {
        CVPixelBufferLockBaseAddress(pixelBuffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, .readOnly) }

        guard let baseAddress = CVPixelBufferGetBaseAddress(pixelBuffer) else {
            return .empty
        }

        let width = CVPixelBufferGetWidth(pixelBuffer)
        let height = CVPixelBufferGetHeight(pixelBuffer)
        let bytesPerRow = CVPixelBufferGetBytesPerRow(pixelBuffer)
        let ptr = baseAddress.assumingMemoryBound(to: UInt8.self)

        var rBins = [Int](repeating: 0, count: RGBHistogramData.binCount)
        var gBins = [Int](repeating: 0, count: RGBHistogramData.binCount)
        var bBins = [Int](repeating: 0, count: RGBHistogramData.binCount)

        let step = 8
        var sampleCount = 0

        for y in stride(from: 0, to: height, by: step) {
            let row = ptr + y * bytesPerRow
            for x in stride(from: 0, to: width, by: step) {
                let px = row + x * 4
                let b = Int(px[0]) >> 3
                let g = Int(px[1]) >> 3
                let r = Int(px[2]) >> 3
                bBins[b] += 1
                gBins[g] += 1
                rBins[r] += 1
                sampleCount += 1
            }
        }

        guard sampleCount > 0 else { return .empty }
        let maxPeak = Float(max(rBins.max() ?? 1, gBins.max() ?? 1, bBins.max() ?? 1, 1))
        return RGBHistogramData(
            red: rBins.map { min(Float($0) / maxPeak, 1.0) },
            green: gBins.map { min(Float($0) / maxPeak, 1.0) },
            blue: bBins.map { min(Float($0) / maxPeak, 1.0) }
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
