import Foundation
import Photos

/// Direct Apple Photos (PhotoKit) persistence layer with optional custom album mirroring.
/// Zero third-party analytics or network dependencies.
final class PhotoLibraryService: Sendable {
    static let defaultAlbumTitle = "VulpesCam"

    enum PhotoLibraryError: LocalizedError {
        case authorizationDenied
        case albumCreationFailed

        var errorDescription: String? {
            switch self {
            case .authorizationDenied:
                return "Photos library access was denied. Enable access in Settings to save captures."
            case .albumCreationFailed:
                return "Unable to locate or create the VulpesCam album."
            }
        }
    }

    func requestAuthorizationIfNeeded() async -> PHAuthorizationStatus {
        let current = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        if current == .authorized || current == .limited {
            return current
        }
        return await PHPhotoLibrary.requestAuthorization(for: .readWrite)
    }

    /// Saves a captured photo (HEIF, JPEG, or DNG/ProRAW data) directly to Apple Photos.
    /// When `mirrorToAlbum` is true, also adds the asset to the dedicated custom album.
    func savePhoto(
        primaryData: Data,
        isRAW: Bool,
        alternateProcessedData: Data? = nil,
        mirrorToAlbum: Bool,
        albumTitle: String = PhotoLibraryService.defaultAlbumTitle
    ) async throws {
        let status = await requestAuthorizationIfNeeded()
        guard status == .authorized || status == .limited else {
            throw PhotoLibraryError.authorizationDenied
        }

        let targetAlbum = mirrorToAlbum ? try await fetchOrCreateAlbum(named: albumTitle) : nil

        try await PHPhotoLibrary.shared().performChanges {
            let creationRequest = PHAssetCreationRequest.forAsset()
            let primaryOptions = PHAssetResourceCreationOptions()
            if isRAW {
                primaryOptions.uniformTypeIdentifier = "com.adobe.raw-image"
                creationRequest.addResource(with: .photo, data: primaryData, options: primaryOptions)
                if let alternateProcessedData {
                    let altOptions = PHAssetResourceCreationOptions()
                    creationRequest.addResource(with: .alternatePhoto, data: alternateProcessedData, options: altOptions)
                }
            } else {
                creationRequest.addResource(with: .photo, data: primaryData, options: primaryOptions)
            }

            if let targetAlbum,
               let placeholder = creationRequest.placeholderForCreatedAsset,
               let albumChangeRequest = PHAssetCollectionChangeRequest(for: targetAlbum) {
                albumChangeRequest.addAssets([placeholder] as NSArray)
            }
        }
    }

    /// Saves a recorded video file directly to Apple Photos and optionally mirrors it to the custom album.
    func saveVideo(
        at fileURL: URL,
        mirrorToAlbum: Bool,
        albumTitle: String = PhotoLibraryService.defaultAlbumTitle
    ) async throws {
        let status = await requestAuthorizationIfNeeded()
        guard status == .authorized || status == .limited else {
            throw PhotoLibraryError.authorizationDenied
        }

        let targetAlbum = mirrorToAlbum ? try await fetchOrCreateAlbum(named: albumTitle) : nil

        try await PHPhotoLibrary.shared().performChanges {
            let creationRequest = PHAssetCreationRequest.forAsset()
            let options = PHAssetResourceCreationOptions()
            options.shouldMoveFile = true
            creationRequest.addResource(with: .video, fileURL: fileURL, options: options)

            if let targetAlbum,
               let placeholder = creationRequest.placeholderForCreatedAsset,
               let albumChangeRequest = PHAssetCollectionChangeRequest(for: targetAlbum) {
                albumChangeRequest.addAssets([placeholder] as NSArray)
            }
        }
    }

    private func fetchOrCreateAlbum(named title: String) async throws -> PHAssetCollection {
        if let existing = findAlbum(named: title) {
            return existing
        }

        var placeholderID: String?
        try await PHPhotoLibrary.shared().performChanges {
            let request = PHAssetCollectionChangeRequest.creationRequestForAssetCollection(withTitle: title)
            placeholderID = request.placeholderForCreatedAssetCollection.localIdentifier
        }

        if let placeholderID,
           let created = PHAssetCollection.fetchAssetCollections(withLocalIdentifiers: [placeholderID], options: nil).firstObject {
            return created
        }

        if let fallback = findAlbum(named: title) {
            return fallback
        }

        throw PhotoLibraryError.albumCreationFailed
    }

    private func findAlbum(named title: String) -> PHAssetCollection? {
        let options = PHFetchOptions()
        options.predicate = NSPredicate(format: "title = %@", title)
        return PHAssetCollection.fetchAssetCollections(with: .album, subtype: .any, options: options).firstObject
    }
}
