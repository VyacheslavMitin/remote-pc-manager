import Foundation
import WatchConnectivity

/// Приёмник настроек с iPhone на часах (WatchConnectivity application
/// context). Дублирующий путь к общему UserDefaults suite: основной
/// источник — iPhone пишет `rpcm.config` прямо в App Group-контейнер
/// (group.ru.vmitin.remotepc), но если контейнер на часах не виден
/// (нет entitlement/группы), WC доставляет контекст сюда и мы кладём
/// его в тот же ключ — WatchConfig читает оба пути одинаково.
///
/// Формат контекста зеркалит ConfigStore.save() (вложенный словарь
/// pc/server/lmstudio/strata/relay/auto_check) — приходит из
/// RemotePC/WatchBridge.pushSettings().
final class WatchSync: NSObject, WCSessionDelegate {
    static let shared = WatchSync()
    private let queue = DispatchQueue(label: "ru.vmitin.remotepc.watchsync")
    private static let appGroup = "group.ru.vmitin.remotepc"
    private static let storageKey = "rpcm.config"

    func activate() {
        guard WCSession.isSupported() else { return }
        queue.async {
            WCSession.default.delegate = self
            WCSession.default.activate()
        }
    }

    func session(_ session: WCSession,
                 activationDidCompleteWith activationState: WCSessionActivationState,
                 error: Error?) {
        if let error {
            print("WatchSync: активация WCSession не удалась: \(error)")
        }
    }

    func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        // Минимальная валидация: без IP нечего применять (фолбэк останется).
        guard let ip = (applicationContext["pc"] as? [String: Any])?["ip"] as? String,
              !ip.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        guard let data = try? JSONSerialization.data(withJSONObject: applicationContext) else { return }
        queue.async {
            let d = UserDefaults(suiteName: Self.appGroup) ?? .standard
            d.set(data, forKey: Self.storageKey)
            print("WatchSync: настройки с iPhone применены (ip=\(ip))")
        }
    }
}
