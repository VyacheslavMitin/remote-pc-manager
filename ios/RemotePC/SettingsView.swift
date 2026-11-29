import SwiftUI
import WatchConnectivity

/// Настройки (порт SettingsDialog из client/settings_dialog.py).
/// Сохраняет в ConfigStore (UserDefaults) и, как десктоп, при смене порта LM
/// шлёт на сервер set_lm_port.
struct SettingsView: View {
    @ObservedObject var model: AppModel
    let onSaved: () -> Void
    @Environment(\.dismiss) private var dismiss

    @State private var ip: String
    @State private var mac: String
    @State private var serverPort: String
    @State private var lmPort: String
    @State private var strataPort: String
    @State private var autoOn: Bool
    @State private var interval: Int
    @State private var relayURL: String
    @State private var relayToken: String
    @State private var saveError: String?
    @State private var pulledFromServer: Bool = false
    @State private var watchStatus: String?

    init(model: AppModel, onSaved: @escaping () -> Void) {
        self.model = model
        self.onSaved = onSaved
        let c = model.cfg
        _ip = State(initialValue: c.pcIP)
        _mac = State(initialValue: c.pcMAC)
        _serverPort = State(initialValue: String(c.serverPort))
        _lmPort = State(initialValue: String(c.lmAPIPort))
        _strataPort = State(initialValue: String(c.strataAPIPort))
        _autoOn = State(initialValue: c.autoCheckEnabled)
        _interval = State(initialValue: c.autoCheckIntervalS)
        _relayURL = State(initialValue: c.wolRelayURL)
        _relayToken = State(initialValue: c.wolRelayToken)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("IP компьютера", text: $ip)
                        .keyboardType(.decimalPad)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    TextField("MAC-адрес (аа:bb:cc:dd:ee:ff)", text: $mac)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Text("Пример: ") + Text("34:5A:60:7C:41:26").foregroundColor(Theme.muted) + Text(" — MAC сетевой карты ПК (ipconfig → MacAddress).")
                        .font(.caption)
                        .foregroundColor(Theme.muted)
                } header: {
                    Text("ПК (Wake-on-LAN)")
                }

                Section {
                    TextField("Порт сервера", text: $serverPort)
                        .keyboardType(.numberPad)
                    Text("Порт app.py на ПК (по умолчанию 8787).")
                        .font(.caption)
                        .foregroundColor(Theme.muted)
                    TextField("Порт LM Studio (API)", text: $lmPort)
                        .keyboardType(.numberPad)
                    Text("Порт API LM Studio на ПК (по умолчанию 4321).")
                        .font(.caption)
                        .foregroundColor(Theme.muted)
                    TextField("Порт Strata (API)", text: $strataPort,
                              prompt: Text("8080").foregroundColor(.gray))
                        .keyboardType(.numberPad)
                        .tint(.gray)
                    Text("Порт API Strata на ПК (по умолчанию 8080; 8090 — это порт веб-релея на NAS, не он).")
                        .font(.caption)
                        .foregroundColor(Theme.muted)
                } header: {
                    Text("Сервер")
                }

                Section {
                    TextField("Веб-сервер (relay WoL)", text: $relayURL,
                              prompt: Text("http://192.168.1.40:8090").foregroundColor(.gray))
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .tint(.gray)
                    Text("Пример: ") + Text("http://192.168.1.40:8090").foregroundColor(Theme.accent) + Text(" — веб-релей на NAS. Адрес без /wol. Токен ниже — тот же, что в client/config.json (wol_token).")
                        .font(.caption)
                        .foregroundColor(Theme.muted)
                    TextField("Токен (X-Token, если включён)", text: $relayToken)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                } header: {
                    Text("WoL relay (рекомендуется)")
                } footer: {
                    Text("iOS не умеет отправлять UDP-broadcast (Apple требует платный аккаунт). Будите ПК через веб-сервер: он сам шлёт magic packet — так же, как веб-версия. Адрес вводите без /wol. Пусто = отправка напрямую с айфона (unicast, может не будить спящий ПК).")
                        .font(.system(size: 12))
                        .foregroundColor(Theme.muted)
                }

                Section {
                    Button {
                        sendToWatch()
                    } label: {
                        Label("Отправить на Apple Watch",
                              systemImage: "applewatch.side.right")
                    }
                    if let ws = watchStatus {
                        Text(ws)
                            .font(.system(size: 12))
                            .foregroundColor(ws.hasPrefix("❌") ? Theme.danger : Theme.muted)
                    }
                } header: {
                    Text("Apple Watch")
                } footer: {
                    Text("Своих настроек у часов нет — всё приходит с iPhone по Bluetooth (WatchConnectivity). Отправьте здесь; на часах применится при открытии приложения.")
                        .font(.system(size: 12))
                        .foregroundColor(Theme.muted)
                }

                Section {
                    Toggle("Автопроверка", isOn: $autoOn)
                    if autoOn {
                        Stepper("Каждые \(interval) с", value: $interval, in: 2...60)
                    }
                }

                Section {
                    Text("Windows: ipconfig (IPv4-адрес) и PowerShell: Get-NetAdapter | Select Name, MacAddress. ПК и айфон должны быть в одной Wi-Fi-сети.")
                        .font(.system(size: 12))
                        .foregroundColor(Theme.muted)
                }

                if let e = saveError {
                    Section {
                        Text(e).foregroundColor(Theme.danger)
                    }
                }
            }
            .navigationTitle("Настройки")
            .navigationBarTitleDisplayMode(.inline)
            .onAppear { pullServerDefaultsOnce() }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Отмена") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Сохранить") { save() }
                        .fontWeight(.semibold)
                }
            }
        }
    }

    /// Один раз при открытии экрана: если в поле ПК стоит заглушка
    /// (пусто / 127.0.0.1 / 192.168.1.100 — настройки после переустановки),
    /// стянуть реальные значения с сервера по LAN (как десктоп при ошибке
    /// подключения) — иначе на часы уйдут дефолты, а не рабочий адрес.
    private func pullServerDefaultsOnce() {
        let placeholders: Set<String> = ["", "127.0.0.1", "192.168.1.100", "localhost"]
        let cur = ip.trimmingCharacters(in: .whitespaces)
        guard placeholders.contains(cur) else { return }
        guard !pulledFromServer else { return }
        pulledFromServer = true
        let sp = Int(serverPort.trimmingCharacters(in: .whitespaces)) ?? 8787
        let hosts = cur.isEmpty ? ["192.168.1.144", "192.168.1.100", "192.168.1.40"]
                              : [cur] + ["192.168.1.144", "192.168.1.100", "192.168.1.40"]
        Task { @MainActor in
            var done = false
            for h in hosts {
                if done { break }
                guard let url = URL(string: "http://\(h):\(sp)/settings_get") else { continue }
                do {
                    let (data, resp) = try await URLSession.shared.data(from: url, delegate: nil)
                    guard (resp as? HTTPURLResponse)?.statusCode == 200 else { continue }
                    guard let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
                    let c = (j["c"] as? [String: Any]) ?? j
                    let pc = c["pc"] as? [String: Any] ?? [:]
                    let srv = c["server"] as? [String: Any] ?? [:]
                    let lm = c["lmstudio"] as? [String: Any] ?? [:]
                    let st = c["strata"] as? [String: Any] ?? [:]
                    let rel = c["relay"] as? [String: Any] ?? [:]
                    let auto = c["auto_check"] as? [String: Any] ?? [:]
                    if let ipv = pc["ip"] as? String, !ipv.isEmpty {
                        ip = ipv
                        if let macv = pc["mac"] as? String, !macv.isEmpty { mac = macv }
                        if let p = srv["port"] as? Int { serverPort = String(p) }
                        if let p = lm["api_port"] as? Int { lmPort = String(p) }
                        if let p = st["api_port"] as? Int { strataPort = String(p) }
                        if let u = rel["url"] as? String, !u.isEmpty { relayURL = u }
                        if let t = rel["token"] as? String, !t.isEmpty { relayToken = t }
                        if let e = auto["enabled"] as? Bool { autoOn = e }
                        if let iv = auto["interval_s"] as? Int { interval = iv }
                        let _ = applyAndPush()
                        done = true
                    }
                } catch { continue }
            }
        }
    }

    /// Отправить настройки на спаренные Apple Watch (WatchConnectivity).
    /// Контекст хранится на часах и доставляется при открытии watch-приложения.
    private func sendToWatch() {
        guard WCSession.isSupported() else {
            watchStatus = "❌ WatchConnectivity недоступен (часы не спарены?)"
            return
        }
        WatchBridge.shared.pushSettings(
            ip: ip.trimmingCharacters(in: .whitespacesAndNewlines),
            mac: mac.trimmingCharacters(in: .whitespacesAndNewlines),
            serverPort: Int(serverPort.trimmingCharacters(in: .whitespaces)) ?? model.cfg.serverPort,
            lmPort: Int(lmPort.trimmingCharacters(in: .whitespaces)) ?? model.cfg.lmAPIPort,
            relayURL: relayURL.trimmingCharacters(in: .whitespacesAndNewlines),
            relayToken: relayToken.trimmingCharacters(in: .whitespacesAndNewlines),
            strataPort: Int(strataPort.trimmingCharacters(in: .whitespaces)) ?? model.cfg.strataAPIPort
        )
        watchStatus = "✅ Отправлено. Откройте приложение на часах — настройки применятся."
    }

    /// Валидация + запись в ConfigStore + отправка на часы (без onSaved/dismiss).
    /// Возвращает false при невалидных значениях (поле saveError).
    @discardableResult
    private func applyAndPush() -> Bool {
        saveError = nil
        let ipV = ip.trimmingCharacters(in: .whitespaces)
        guard !ipV.isEmpty else { saveError = "Укажите IP компьютера"; return false }
        guard let sp = Int(serverPort.trimmingCharacters(in: .whitespaces)),
              sp >= 1, sp <= 65535 else { saveError = "Порт сервера: число от 1 до 65535"; return false }
        guard let lp = Int(lmPort.trimmingCharacters(in: .whitespaces)),
              lp >= 1, lp <= 65535 else { saveError = "Порт LM Studio: число от 1 до 65535"; return false }
        guard let sp2 = Int(strataPort.trimmingCharacters(in: .whitespaces)),
              sp2 >= 1, sp2 <= 65535 else { saveError = "Порт Strata: число от 1 до 65535"; return false }

        let oldLM = model.cfg.lmAPIPort
        model.cfg.pcIP = ipV
        model.cfg.pcMAC = ConfigStore.normalizeMAC(mac)
        model.cfg.serverPort = sp
        model.cfg.lmAPIPort = lp
        model.cfg.strataAPIPort = sp2
        model.cfg.autoCheckEnabled = autoOn
        model.cfg.autoCheckIntervalS = max(2, interval)
        model.cfg.wolRelayURL = relayURL.trimmingCharacters(in: .whitespaces)
        model.cfg.wolRelayToken = relayToken.trimmingCharacters(in: .whitespaces)
        model.cfg.save()

        if WCSession.isSupported() { sendToWatch() }
        if lp != oldLM {
            let api = ApiClient(host: ipV, port: sp)
            Task { try? await api.command("set_lm_port", args: ["port": lp], timeout: 4) }
        }
        return true
    }

    private func save() {
        guard applyAndPush() else { return }
        onSaved()
        dismiss()
    }
}
