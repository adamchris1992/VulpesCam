import Photos
import SwiftUI

/// In-app viewer for the most recent photo or video thumbnail captured in VulpesCam.
/// Apple's `photos-redirect://` URL scheme only opens the Photos app to its last-viewed
/// screen and cannot deep-link to the latest photo, so this sheet lets the user inspect
/// their most recent capture immediately with pinch-to-zoom and an optional jump to Photos.
struct LatestCaptureSheet: View {
    let image: UIImage?
    let summary: String?
    let onOpenApplePhotos: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var loadedLibraryImage: UIImage?
    @State private var zoomScale: CGFloat = 1.0
    @GestureState private var gestureScale: CGFloat = 1.0

    private var displayedImage: UIImage? {
        image ?? loadedLibraryImage
    }

    var body: some View {
        NavigationStack {
            ZStack {
                Color.vulpesBlack.ignoresSafeArea()

                if let displayedImage {
                    Image(uiImage: displayedImage)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .scaleEffect(max(1.0, min(zoomScale * gestureScale, 5.0)))
                        .gesture(
                            MagnificationGesture()
                                .updating($gestureScale) { value, state, _ in
                                    state = value
                                }
                                .onEnded { value in
                                    zoomScale = max(1.0, min(zoomScale * value, 5.0))
                                }
                        )
                        .onTapGesture(count: 2) {
                            withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
                                zoomScale = zoomScale > 1.1 ? 1.0 : 2.5
                            }
                        }
                } else {
                    VStack(spacing: 12) {
                        Image(systemName: "photo.on.rectangle.angled")
                            .font(.system(size: 36))
                            .foregroundColor(.vulpesMuted)
                        Text("No recent capture in this session")
                            .font(.system(size: 14, weight: .medium))
                            .foregroundColor(.vulpesMuted)
                        Button("Open Apple Photos") {
                            onOpenApplePhotos()
                        }
                        .font(.system(size: 13, weight: .bold))
                        .foregroundColor(.black)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 9)
                        .background(Color.vulpesAmber)
                        .clipShape(Capsule())
                    }
                }
            }
            .navigationTitle(summary ?? "Latest Capture")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Apple Photos") {
                        onOpenApplePhotos()
                    }
                    .foregroundColor(.vulpesAmber)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") {
                        dismiss()
                    }
                    .fontWeight(.semibold)
                    .foregroundColor(.white)
                }
            }
            .toolbarColorScheme(.dark, for: .navigationBar)
        }
        .preferredColorScheme(.dark)
        .task {
            if image == nil {
                loadedLibraryImage = await fetchMostRecentLibraryImage()
            }
        }
    }

    private func fetchMostRecentLibraryImage() async -> UIImage? {
        let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        guard status == .authorized || status == .limited else { return nil }

        let options = PHFetchOptions()
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        options.fetchLimit = 1
        guard let asset = PHAsset.fetchAssets(with: options).firstObject else { return nil }

        return await withCheckedContinuation { continuation in
            let reqOptions = PHImageRequestOptions()
            reqOptions.deliveryMode = .highQualityFormat
            reqOptions.isNetworkAccessAllowed = true
            reqOptions.isSynchronous = false
            PHImageManager.default().requestImage(
                for: asset,
                targetSize: CGSize(width: 2048, height: 2048),
                contentMode: .aspectFit,
                options: reqOptions
            ) { result, info in
                let isDegraded = (info?[PHImageResultIsDegradedKey] as? Bool) ?? false
                if !isDegraded {
                    continuation.resume(returning: result)
                }
            }
        }
    }
}
