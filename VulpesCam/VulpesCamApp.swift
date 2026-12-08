import SwiftUI

@main
struct VulpesCamApp: App {
    @StateObject private var cameraEngine = CameraEngine()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            ContentView(engine: cameraEngine)
                .onAppear {
                    if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil {
                        cameraEngine.start()
                    }
                }
                .onChange(of: scenePhase) { _, newPhase in
                    guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else { return }
                    switch newPhase {
                    case .inactive:
                        cameraEngine.clearViewfinderFrame()
                    case .background:
                        cameraEngine.clearViewfinderFrame()
                        cameraEngine.recordBackgroundTimestamp()
                    case .active:
                        cameraEngine.handleForegroundReturn()
                    default:
                        break
                    }
                }
        }
    }
}
