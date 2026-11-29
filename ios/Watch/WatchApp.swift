import SwiftUI

@main
struct RemotePCWatchApp: App {
    @StateObject private var model = WatchModel()

    init() {
        // Приём настроек с iPhone (WatchConnectivity → общий UserDefaults suite).
        // iPhone пишет тот же ключ `rpcm.config` в App Group при каждом
        // сохранении настроек — на часах значения подхватятся при следующей
        // проверке/открытии без перезапуска.
        WatchSync.shared.activate()
    }

    var body: some Scene {
        WindowGroup {
            WatchRootView(model: model)
        }
    }
}
