import SwiftUI

@main
struct VulpesCamApp: App {
    @StateObject private var cameraEngine = CameraEngine()

    var body: some Scene {
        WindowGroup {
            ContentView(engine: cameraEngine)
                .onAppear {
                    if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil {
                        cameraEngine.start()
                    }
                }
        }
    }
}
