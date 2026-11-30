import SwiftUI

@main
struct VulpesCamApp: App {
    @StateObject private var cameraEngine = CameraEngine()

    var body: some Scene {
        WindowGroup {
            ContentView(engine: cameraEngine)
                .onAppear {
                    cameraEngine.start()
                }
        }
    }
}
