import Foundation

/// Manages direct-to-disk recording and RAW/HEIF export onto an external USB-C SSD
/// via a user-selected security-scoped folder URL.
@MainActor
final class ExternalStorageService: ObservableObject {
    @Published private(set) var externalFolderURL: URL?
    @Published var isExternalRecordingEnabled: Bool = false

    var destinationName: String {
        externalFolderURL?.lastPathComponent ?? "Internal Photos"
    }

    var isReadyForExternalWrite: Bool {
        isExternalRecordingEnabled && externalFolderURL != nil
    }

    func setExternalFolder(_ url: URL) {
        if let previous = externalFolderURL {
            previous.stopAccessingSecurityScopedResource()
        }
        _ = url.startAccessingSecurityScopedResource()
        externalFolderURL = url
        isExternalRecordingEnabled = true
    }

    func clearExternalFolder() {
        externalFolderURL?.stopAccessingSecurityScopedResource()
        externalFolderURL = nil
        isExternalRecordingEnabled = false
    }

    nonisolated static func makeCaptureURL(in folderURL: URL, prefix: String, ext: String) -> URL {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let stamp = formatter.string(from: Date())
        let shortID = UUID().uuidString.prefix(4)
        return folderURL.appendingPathComponent("\(prefix)-\(stamp)-\(shortID).\(ext)")
    }
}
