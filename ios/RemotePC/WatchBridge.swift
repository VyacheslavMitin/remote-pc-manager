import Foundation
import WatchConnectivity

/// Мост WatchConnectivity: отдаёт настройки с iPhone на спаренные Apple Watch
/// (application context — доставляется при следующем открытии watch-приложения).
///
/// Почему именно WatchConnectivity: буфер обмена на watchOS не существует
/// (UIPasteboard недоступен в watchOS SDK), а App Group-контейнер локален
/// для каждого устройства — общие механизмы между iPhone и Watch не работают.
final class WatchBridge: NSObject, WCSessionDelegate {
    static let shared = WatchBridge()
    private let queue = DispatchQueue(label: "ru.vmitin.remotepc.watchbridge")
    /// Контекст, ожидающий активации сессии (отправка до активации молча
    /// падает с ошибкой сессии — копим и досылаем, когда сессия оживёт).
    private var pendingContext: [String: Any]?

    func activate() {
        guard WCSession.isSupported() else { return }
        queue.async {
            WCSession.default.delegate = self
            WCSession.default.activate()
        }
    }

    // iOS-only: в watchOS SDK эти колбэки помечены unavailable.
    // (WatchBridge компилируется в оба таргета — общий исходник.)
    #if !os(watchOS)
    // Сессия может деактивироваться (спящий режим, Bluetooth) — реактивируем.
    func sessionDidBecomeInactive(_ session: WCSession) {
        queue.async { WCSession.default.activate() }
    }

    func sessionDidDeactivate(_ session: WCSession) {
        queue.async { WCSession.default.activate() }
    }
    #endif

    // Обязательный для delegate в новых SDK: фиксируем состояние активации.
    func session(_ session: WCSession,
                 activationDidCompleteWith activationState: WCSessionActivationState,
                 error: Error?) {
        if let error {
            print("WatchBridge: активация WCSession не удалась: \(error)")
        }
        // Активация завершилась — досылаем отложенный контекст (если был).
        if activationState == .activated, let pending = pendingContext {
            let ctx = pending
            pendingContext = nil
            queue.async {
                do {
                    try WCSession.default.updateApplicationContext(ctx)
                    print("WatchBridge: отправлены отложенные настройки на Apple Watch")
                } catch {
                    print("WatchBridge: ошибка досылки: \(error)")
                }
            }
        }
    }

    // watchOS-сторона: iPhone шлёт updateApplicationContext — принимаем и
    // раскладываем в suite часов (WatchConfig.apply). iOS-таргет этот
    // колбэк не реализует (там пишет свой ConfigStore).
    #if os(watchOS)
    func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        queue.async { WatchConfig.apply(iPhoneContext: applicationContext) }
    }
    #endif

    /// Отправить настройки на часы. Контекст хранится на стороне часов
    /// и доставляется, когда watch-приложение откроется. Плоский словарь
    /// (WatchConfig.apply(iPhoneContext:) раскладывает его в вложенный
    /// rpcm.config в suite часов — никакого хардкода на часах).
    func pushSettings(ip: String, mac: String, serverPort: Int,
                      lmPort: Int = 4321, relayURL: String, relayToken: String,
                      strataPort: Int = 8080) {
        guard WCSession.isSupported() else { return }
        let dict: [String: Any] = [
            "v": 1,
            "ip": ip,
            "mac": mac,
            "server_port": serverPort,
            "lm_port": lmPort,
            "relay_url": relayURL,
            "relay_token": relayToken,
            "strata_port": strataPort,
        ]
        queue.async {
            if WCSession.default.activationState == .activated {
                self.sendContext(dict)
            } else {
                // Сессия ещё не активна (первый запуск, BT не поднял канал) —
                // не теряем контекст: сохраним и дослём в activationDidComplete.
                self.pendingContext = dict
                WCSession.default.delegate = self
                WCSession.default.activate()
            }
        }
    }

    private func sendContext(_ dict: [String: Any]) {
        do {
            try WCSession.default.updateApplicationContext(dict)
            print("WatchBridge: настройки отправлены на Apple Watch")
        } catch {
            print("WatchBridge: ошибка отправки: \(error)")
        }
    }
}
