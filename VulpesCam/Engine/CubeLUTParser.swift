import Foundation

/// Parsed 3D LUT ready for `CIFilter.colorCubeWithColorSpace()`.
public struct ParsedCubeLUT: Sendable, Equatable {
    public let name: String
    public let dimension: Int
    public let data: Data

    public init(name: String, dimension: Int, data: Data) {
        self.name = name
        self.dimension = dimension
        self.data = data
    }
}

/// Parses industry-standard `.cube` 3D LUT files (including `LUT_3D_SIZE` and optional comments/title).
public enum CubeLUTParser {
    public enum ParseError: LocalizedError {
        case invalidHeader
        case invalidEntryCount(expected: Int, actual: Int)

        public var errorDescription: String? {
            switch self {
            case .invalidHeader:
                return "Invalid .cube LUT: missing LUT_3D_SIZE."
            case .invalidEntryCount(let expected, let actual):
                return "Invalid .cube LUT: expected \(expected) RGB entries, found \(actual)."
            }
        }
    }

    public static func parse(contents: String, name: String) throws -> ParsedCubeLUT {
        var dimension: Int?
        var title = name
        var cubeFloats: [Float] = []

        for rawLine in contents.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty || line.hasPrefix("#") {
                continue
            }
            if line.hasPrefix("TITLE") {
                let cleaned = line.replacingOccurrences(of: "TITLE", with: "")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                    .trimmingCharacters(in: CharacterSet(charactersIn: "\""))
                if !cleaned.isEmpty {
                    title = cleaned
                }
                continue
            }
            if line.hasPrefix("LUT_3D_SIZE") {
                let parts = line.split(whereSeparator: { $0.isWhitespace })
                if parts.count >= 2, let size = Int(parts[1]), size >= 2, size <= 64 {
                    dimension = size
                    cubeFloats.reserveCapacity(size * size * size * 4)
                }
                continue
            }
            if line.hasPrefix("DOMAIN_MIN") || line.hasPrefix("DOMAIN_MAX") || line.hasPrefix("LUT_1D_SIZE") {
                continue
            }

            let comps = line.split(whereSeparator: { $0.isWhitespace })
            if comps.count >= 3,
               let r = Float(comps[0]),
               let g = Float(comps[1]),
               let b = Float(comps[2]) {
                cubeFloats.append(min(max(r, 0), 1))
                cubeFloats.append(min(max(g, 0), 1))
                cubeFloats.append(min(max(b, 0), 1))
                cubeFloats.append(1.0)
            }
        }

        guard let dim = dimension else {
            throw ParseError.invalidHeader
        }
        let expectedEntries = dim * dim * dim
        let actualEntries = cubeFloats.count / 4
        guard actualEntries == expectedEntries else {
            throw ParseError.invalidEntryCount(expected: expectedEntries, actual: actualEntries)
        }

        let data = cubeFloats.withUnsafeBufferPointer { Data(buffer: $0) }
        return ParsedCubeLUT(name: title, dimension: dim, data: data)
    }

    /// Built-in film emulation 3D LUTs (warm Kodak-style & cool cinema Rec.709 conversion)
    /// so users can test real-time 3D LUT monitoring immediately without importing external files.
    public static func builtInRec709LUT() -> ParsedCubeLUT {
        let dim = 16
        var floats: [Float] = []
        floats.reserveCapacity(dim * dim * dim * 4)
        for b in 0..<dim {
            for g in 0..<dim {
                for r in 0..<dim {
                    let rf = Float(r) / Float(dim - 1)
                    let gf = Float(g) / Float(dim - 1)
                    let bf = Float(b) / Float(dim - 1)

                    // Gentle S-curve + warm midtone/highlight film roll-off
                    let lift: Float = 0.02
                    let rOut = min(max(pow(rf, 0.92) * 1.03 + lift * (1 - rf), 0), 1)
                    let gOut = min(max(pow(gf, 0.96) + lift * 0.5 * (1 - gf), 0), 1)
                    let bOut = min(max(pow(bf, 1.04) * 0.96, 0), 1)
                    floats.append(rOut)
                    floats.append(gOut)
                    floats.append(bOut)
                    floats.append(1.0)
                }
            }
        }
        let data = floats.withUnsafeBufferPointer { Data(buffer: $0) }
        return ParsedCubeLUT(name: "Vulpes Film 709", dimension: dim, data: data)
    }

    /// Loads all `.cube` LUT files bundled in the app alongside the built-in `Vulpes Film 709` LUT.
    public static func loadBundledLUTs(bundle: Bundle = .main) -> [ParsedCubeLUT] {
        var results: [ParsedCubeLUT] = [builtInRec709LUT()]
        let flatURLs = bundle.urls(forResourcesWithExtension: "cube", subdirectory: nil) ?? []
        let subURLs = bundle.urls(forResourcesWithExtension: "cube", subdirectory: "luts") ?? []
        var seen = Set<String>()
        let allURLs = (flatURLs + subURLs).filter { seen.insert($0.lastPathComponent).inserted }
        for url in allURLs.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            if let contents = try? String(contentsOf: url, encoding: .utf8) {
                let fallbackName = url.deletingPathExtension().lastPathComponent
                    .replacingOccurrences(of: "-", with: " ")
                    .capitalized
                if let parsed = try? parse(contents: contents, name: fallbackName) {
                    results.append(parsed)
                }
            }
        }
        return results
    }
}
