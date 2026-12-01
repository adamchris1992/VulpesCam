import AVFoundation
import CoreImage
import CoreImage.CIFilterBuiltins
import Foundation

/// Bakes a `.cube` 3D LUT and optional halation/film grain into a recorded `.mov` video
/// using `AVMutableVideoComposition(asset:applyingCIFiltersWithHandler:)` and `AVAssetExportSession`.
enum VideoLookBaker {
    enum BakeError: LocalizedError {
        case exportSessionUnavailable
        case exportFailed(String)

        var errorDescription: String? {
            switch self {
            case .exportSessionUnavailable:
                return "Unable to create video export session for LUT baking."
            case .exportFailed(let reason):
                return "Video LUT baking failed: \(reason)"
            }
        }
    }

    static func bakeLook(
        onto sourceURL: URL,
        lut: ParsedCubeLUT?,
        halation: Bool,
        grain: Bool
    ) async throws -> URL {
        guard lut != nil || halation || grain else {
            return sourceURL
        }

        let asset = AVURLAsset(url: sourceURL)
        let composition = try await AVMutableVideoComposition.videoComposition(
            with: asset,
            applyingCIFiltersWithHandler: { request in
                var output = request.sourceImage.clampedToExtent()

                if let lut {
                    output = MetalViewfinderRenderer.applyColorCube(lut, to: output)
                }
                if halation {
                    let bloom = CIFilter.bloom()
                    bloom.inputImage = output
                    bloom.intensity = 0.22
                    bloom.radius = 6.0
                    output = bloom.outputImage ?? output
                }
                if grain {
                    let noise = CIFilter.randomGenerator().outputImage?
                        .cropped(to: request.sourceImage.extent)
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

                request.finish(with: output.cropped(to: request.sourceImage.extent), context: nil)
            }
        )

        let outputURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("VulpesCam-Graded-\(UUID().uuidString)")
            .appendingPathExtension("mov")

        guard let exporter = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetHighestQuality) else {
            throw BakeError.exportSessionUnavailable
        }
        exporter.outputURL = outputURL
        exporter.outputFileType = .mov
        exporter.videoComposition = composition
        exporter.shouldOptimizeForNetworkUse = false

        await exporter.export()

        if exporter.status == .completed {
            try? FileManager.default.removeItem(at: sourceURL)
            return outputURL
        } else {
            throw BakeError.exportFailed(exporter.error?.localizedDescription ?? "Unknown export error")
        }
    }
}
