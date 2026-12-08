import Foundation
import Photos
import UIKit

/// Direct Apple Photos (PhotoKit) persistence layer.
/// Saves all photos and videos directly to the standard Apple Photo Library.
/// Zero third-party analytics or network dependencies.
final class PhotoLibraryService: Sendable {
    enum PhotoLibraryError: LocalizedError {
        case authorizationDenied

        var errorDescription: String? {
            switch self {
            case .authorizationDenied:
                return "Photos library access was denied. Enable access in Settings to save captures."
            }
        }
    }

    func requestAuthorizationIfNeeded() async -> PHAuthorizationStatus {
        let current = PHPhotoLibrary.authorizationStatus(for: .addOnly)
        if current == .authorized || current == .limited {
            return current
        }
        return await PHPhotoLibrary.requestAuthorization(for: .addOnly)
    }

    /// Saves a captured photo (HEIF, JPEG, or DNG/ProRAW data) directly to Apple Photos.
    @discardableResult
    func savePhoto(
        primaryData: Data,
        isRAW: Bool,
        alternateProcessedData: Data? = nil
    ) async throws -> String? {
        let status = await requestAuthorizationIfNeeded()
        guard status == .authorized || status == .limited else {
            throw PhotoLibraryError.authorizationDenied
        }

        var localID: String?
        try await PHPhotoLibrary.shared().performChanges {
            let creationRequest = PHAssetCreationRequest.forAsset()
            localID = creationRequest.placeholderForCreatedAsset?.localIdentifier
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
        }
        return localID
    }

    /// Saves a recorded video file directly to Apple Photos.
    @discardableResult
    func saveVideo(at fileURL: URL) async throws -> String? {
        let status = await requestAuthorizationIfNeeded()
        guard status == .authorized || status == .limited else {
            throw PhotoLibraryError.authorizationDenied
        }

        var localID: String?
        try await PHPhotoLibrary.shared().performChanges {
            let creationRequest = PHAssetCreationRequest.forAsset()
            localID = creationRequest.placeholderForCreatedAsset?.localIdentifier
            let options = PHAssetResourceCreationOptions()
            options.shouldMoveFile = true
            creationRequest.addResource(with: .video, fileURL: fileURL, options: options)
        }
        return localID
    }
}
