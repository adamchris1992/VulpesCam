import AVKit
import SwiftUI
import UIKit

/// Bridges physical hardware shutter presses (Volume Up/Down & iPhone 16+ Camera Control)
/// via `AVCaptureEventInteraction` (iOS 17.2+). Required by `LockedCameraCaptureExtension`
/// and also enables hardware shutter capture in the main app.
struct HardwareShutterView: UIViewRepresentable {
    let onShutterPressed: () -> Void

    func makeUIView(context: Context) -> UIView {
        let view = UIView(frame: .zero)
        view.backgroundColor = .clear
        view.isUserInteractionEnabled = false

        if #available(iOS 17.2, *) {
            let interaction = AVCaptureEventInteraction { event in
                if event.phase == .began {
                    Task { @MainActor in
                        onShutterPressed()
                    }
                }
            }
            view.addInteraction(interaction)
        }
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {}
}
