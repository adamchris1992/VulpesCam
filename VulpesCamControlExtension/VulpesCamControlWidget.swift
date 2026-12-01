import AppIntents
import SwiftUI
import WidgetKit

@main
struct VulpesCamControlBundle: WidgetBundle {
    var body: some Widget {
        if #available(iOS 18.0, *) {
            VulpesCamLockControl()
        }
    }
}

@available(iOS 18.0, *)
struct VulpesCamLockControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "com.vulpes.vulpescam.lock-camera-control") {
            ControlWidgetButton(action: VulpesCaptureIntent()) {
                Label("VulpesCam", systemImage: "camera.aperture")
            }
        }
        .displayName("VulpesCam")
        .description("Launch VulpesCam from the Lock Screen, Control Center, or Action Button.")
    }
}
