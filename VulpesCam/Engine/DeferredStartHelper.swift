import AVFoundation
import Foundation

/// Encapsulates AVFoundation's Deferred Start API (iOS 26+) with safe SDK-agnostic
/// compilation so preview-first initialization works on iOS 26+ devices while
/// still compiling cleanly on earlier Xcode SDKs.
enum DeferredStartHelper {
    /// Configures `isDeferredStartEnabled` on an `AVCaptureOutput` when supported.
    /// - Parameters:
    ///   - output: The capture output to configure.
    ///   - enabled: `false` for preview-critical outputs (e.g. `AVCaptureVideoDataOutput`),
    ///     `true` for secondary outputs (`AVCapturePhotoOutput`, `AVCaptureMovieFileOutput`).
    @discardableResult
    static func configureDeferredStart(on output: AVCaptureOutput, enabled: Bool) -> Bool {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            guard output.isDeferredStartSupported else { return false }
            output.isDeferredStartEnabled = enabled
            return true
        }
        #endif
        let supportedSel = NSSelectorFromString("isDeferredStartSupported")
        let setterSel = NSSelectorFromString("setDeferredStartEnabled:")
        if output.responds(to: supportedSel), output.responds(to: setterSel) {
            if let isSupported = output.value(forKey: "deferredStartSupported") as? Bool, isSupported {
                output.setValue(enabled, forKey: "deferredStartEnabled")
                return true
            }
        }
        return false
    }

    /// Triggers deferred start on the session if manual deferred start is active.
    static func runDeferredStartIfNeeded(on session: AVCaptureSession) {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            session.runDeferredStartWhenNeeded()
            return
        }
        #endif
        let sel = NSSelectorFromString("runDeferredStartWhenNeeded")
        if session.responds(to: sel) {
            session.perform(sel)
        }
    }
}
