import SwiftUI

@main
struct RemotePCWatchApp: App {
    @StateObject private var model = WatchModel()

    var body: some Scene {
        WindowGroup {
            WatchRootView(model: model)
                .onAppear {
                    WatchConfig.bootstrapFromWCSession()
                    WatchBridge.shared.activate()
                }
                .onReceive(NotificationCenter.default.publisher(for: WatchConfig.didReceiveSettings)) { _ in
                    model.refreshOnSettings()
                }
        }
    }
}
