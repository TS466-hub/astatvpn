#if os(iOS)
import Flutter
import UIKit
#else
import Cocoa
import FlutterMacOS
#endif
import NetworkExtension
#if os(iOS)
import ActivityKit
#endif

/// Связь экрана с системным VPN на iOS и macOS: те же каналы и те же ответы, что на Android.
final class VpnChannel: NSObject, FlutterStreamHandler {
    private var manager: NETunnelProviderManager?
    private var sink: FlutterEventSink?
    private var timer: Timer?
    private var rx: Int64 = 0
    private var tx: Int64 = 0
    private var lastError: String?
    private var lastLog = ""
    private var hasTrafficSample = false
    private var trafficUnavailable = false
    private var nextTrafficRequest = Date.distantPast
    private var systemNotes: [String] = UserDefaults.standard.stringArray(forKey: "vpn.systemNotes") ?? []
    private var previousState = "disconnected"
    private var userStopped = false
    private var attempt = UUID()
    private var startedAt = Date.distantPast
    private var reachedConnected = false
    private var retriedStart = false
    private var serverName: String?
    private var autoTarget: String?
    /// Для «Авто»: тег выхода → имя сервера (передаёт экран при подключении, хранится в настройке VPN).
    private var autoNames: [String: String] = [:]
    private var observer: NSObjectProtocol?
    private var stopObserver: NSObjectProtocol?
    private var serverObserver: NSObjectProtocol?
    private var foregroundObserver: NSObjectProtocol?
    private let work = DispatchQueue(label: "astat.vpn.core")

    static func register(with messenger: FlutterBinaryMessenger) -> VpnChannel {
        let channel = VpnChannel()
        FlutterMethodChannel(name: "astat/vpn", binaryMessenger: messenger).setMethodCallHandler(channel.handle)
        FlutterEventChannel(name: "astat/vpn/events", binaryMessenger: messenger).setStreamHandler(channel)
        channel.observer = NotificationCenter.default.addObserver(forName: .NEVPNStatusDidChange, object: nil, queue: .main) { [weak channel] note in
            guard let channel, let connection = note.object as? NEVPNConnection, connection === channel.manager?.connection else { return }
            channel.statusChanged()
        }
        #if os(iOS)
        // «Отключить» в Live Activity: отключил человек, сбоем это не считаем
        channel.stopObserver = NotificationCenter.default.addObserver(forName: .astatVpnStopRequested, object: nil, queue: .main) { [weak channel] _ in
            channel?.userStopped = true
        }
        // сервер сменили из виджета: перечитываем настройку VPN (имя сервера, таблицу «Авто», объект подключения)
        channel.serverObserver = NotificationCenter.default.addObserver(forName: .astatVpnServerChanged, object: nil, queue: .main) { [weak channel] _ in
            channel?.load { _ in channel?.statusChanged() }
        }
        // Live Activity можно начать только с открытым приложением: при возврате на экран восстанавливаем её
        // (iOS убирает её через 8 часов, а отключение в фоне приложение могло не увидеть)
        channel.foregroundObserver = NotificationCenter.default.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak channel] _ in
            channel?.syncActivity()
        }
        #endif
        channel.load { _ in channel.statusChanged() }
        return channel
    }

    // MARK: состояние

    func onListen(withArguments arguments: Any?, eventSink events: @escaping FlutterEventSink) -> FlutterError? {
        sink = events
        statusChanged()
        return nil
    }

    func onCancel(withArguments arguments: Any?) -> FlutterError? {
        sink = nil
        return nil
    }

    private var state: String {
        switch manager?.connection.status {
        case .connecting, .reasserting: return "connecting"
        case .connected: return "connected"
        case .disconnecting: return "stopping"
        default: return "disconnected"
        }
    }

    private func snapshot() -> [String: Any?] {
        let connected = state == "connected"
        let since = connected ? Int64((manager?.connection.connectedDate ?? Date()).timeIntervalSince1970 * 1000) : 0
        return ["state": state, "since": since, "error": lastError, "rx": connected ? rx : 0, "tx": connected ? tx : 0,
                "trafficAvailable": connected && hasTrafficSample, "name": serverName,
                "auto": connected ? autoTarget : nil]
    }

    private func statusChanged() {
        let current = state
        let wasActive = previousState != "disconnected"
        if current != previousState {
            record("Состояние по данным iOS: \(current)")
        }
        previousState = current
        switch current {
        case "connected":
            lastError = nil
            reachedConnected = true
            startTrafficTimer()
        case "disconnected":
            stopTrafficTimer()
            rx = 0
            tx = 0
            autoTarget = nil
            hasTrafficSample = false
            // расширение оставляет причину сбоя в общей папке
            if let text = try? String(contentsOf: AstatShared.errorFile, encoding: .utf8), !text.isEmpty {
                lastError = text
                try? FileManager.default.removeItem(at: AstatShared.errorFile)
            } else if wasActive && !userStopped {
                readDisconnectError()
            }
        default:
            break
        }
        syncActivity()
        sink?(snapshot())
    }

    /// Что показать в Live Activity: у «Авто» — с выбранной страной.
    private var displayServer: String {
        let name = serverName ?? ""
        guard let tag = autoTarget, let picked = autoNames[tag] else { return name.isEmpty ? "AstatVPN" : name }
        return name.isEmpty ? picked : "\(name) → \(picked)"
    }

    private static let liveActivityKey = "astat.liveActivity"
    private static var liveActivityEnabled: Bool {
        UserDefaults.standard.object(forKey: liveActivityKey) as? Bool ?? true
    }

    private var activitySyncing = false
    private var activityDirty = false

    /// Приводит Live Activity в соответствие с состоянием: есть, пока VPN подключён.
    private func syncActivity() {
        #if os(iOS)
        guard #available(iOS 16.2, *) else { return }
        // по одной синхронизации за раз: иначе два вызова подряд могли бы начать две Live Activity
        guard !activitySyncing else { activityDirty = true; return }
        activitySyncing = true
        // в настройках приложения баннер можно выключить: тогда Live Activity нет совсем
        let connected = state == "connected" && Self.liveActivityEnabled
        let since = manager?.connection.connectedDate ?? Date()
        let content = AstatVpnAttributes.ContentState(server: displayServer, since: since)
        Task { @MainActor in
            defer {
                self.activitySyncing = false
                if self.activityDirty {
                    self.activityDirty = false
                    self.syncActivity()
                }
            }
            let activities = Activity<AstatVpnAttributes>.activities
            guard connected else {
                for activity in activities { await activity.end(nil, dismissalPolicy: .immediate) }
                return
            }
            // лишние (остались от прошлых запусков) закрываем, одну оставляем
            for activity in activities.dropFirst() { await activity.end(nil, dismissalPolicy: .immediate) }
            if let current = activities.first, current.activityState == .active {
                if current.content.state != content {
                    await current.update(ActivityContent(state: content, staleDate: nil))
                }
                return
            }
            if let stale = activities.first { await stale.end(nil, dismissalPolicy: .immediate) }
            // начать Live Activity iOS даёт только открытому приложению; из фона не пробуем
            guard ActivityAuthorizationInfo().areActivitiesEnabled, UIApplication.shared.applicationState != .background else { return }
            do {
                _ = try Activity.request(attributes: AstatVpnAttributes(), content: ActivityContent(state: content, staleDate: nil), pushType: nil)
            } catch {
                // в фоне iOS начать не даёт: начнём, когда приложение откроют
                self.record("Live Activity не запущена: \(error.localizedDescription)")
            }
        }
        #endif
    }

    private func startTrafficTimer() {
        guard timer == nil else { return }
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in self?.askTraffic() }
        self.timer = timer
        RunLoop.main.add(timer, forMode: .common)
        askTraffic()
    }

    private func stopTrafficTimer() {
        timer?.invalidate()
        timer = nil
    }

    /// Счётчики из файла, который расширение обновляет раз в секунду. nil — файла нет или он не этой сессии.
    private func trafficFromFile(since connectedDate: Date?) -> (Int64, Int64)? {
        guard let file = AstatShared.trafficFile, let data = try? Data(contentsOf: file),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let at = (json["at"] as? NSNumber)?.doubleValue, Date().timeIntervalSince1970 - at < 5,
              let started = (json["started"] as? NSNumber)?.doubleValue
        else { return nil }
        // файл прошлой сессии: расширение могло не успеть его удалить
        if let connectedDate, started < connectedDate.timeIntervalSince1970 - 10 { return nil }
        autoTarget = json["auto"] as? String
        if let problem = json["error"] as? String {
            if !trafficUnavailable { record("Расширение не смогло прочитать счётчики: \(problem)") }
            trafficUnavailable = true
            return nil
        }
        guard let rx = json["rx"] as? NSNumber, let tx = json["tx"] as? NSNumber else { return nil }
        return (rx.int64Value, tx.int64Value)
    }

    private func askTraffic() {
        guard let session = manager?.connection as? NETunnelProviderSession,
              session.status == .connected else { return }
        let connectedDate = session.connectedDate
        if let (rx, tx) = trafficFromFile(since: connectedDate) {
            trafficUnavailable = false
            hasTrafficSample = true
            self.rx = rx
            self.tx = tx
            syncActivity()
            sink?(snapshot())
            return
        }
        // файл появляется через секунду после подключения: пока ждём его, а не дёргаем расширение
        if AstatShared.trafficFile != nil, let connectedDate, Date().timeIntervalSince(connectedDate) < 4 { return }
        guard Date() >= nextTrafficRequest else { return }
        askProvider("traffic", on: session) { [weak self] reply, error in
            guard let self, session === self.manager?.connection,
                  session.status == .connected, session.connectedDate == connectedDate else { return }
            guard let reply, let json = try? JSONSerialization.jsonObject(with: reply) as? [String: Any],
                  let rx = json["rx"] as? NSNumber, let tx = json["tx"] as? NSNumber else {
                if !self.trafficUnavailable {
                    let reason = (reply.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] })?["error"] as? String
                    self.record("Расширение не вернуло счётчики трафика. \(reason ?? error ?? "")")
                }
                self.trafficUnavailable = true
                self.nextTrafficRequest = Date().addingTimeInterval(5)
                if self.hasTrafficSample {
                    self.hasTrafficSample = false
                    self.sink?(self.snapshot())
                }
                return
            }
            self.trafficUnavailable = false
            self.hasTrafficSample = true
            self.autoTarget = json["auto"] as? String
            self.rx = rx.int64Value
            self.tx = tx.int64Value
            self.syncActivity()
            self.sink?(self.snapshot())
        }
    }

    private func record(_ message: String) {
        let timestamp = ISO8601DateFormatter().string(from: Date())
        systemNotes = Array((systemNotes + ["\(timestamp) [iOS / приложение] \(message)"]).suffix(24))
        UserDefaults.standard.set(systemNotes, forKey: "vpn.systemNotes")
    }

    private func readDisconnectError() {
        guard #available(iOS 16, macOS 13, *), let connection = manager?.connection else { return }
        let attempt = self.attempt
        connection.fetchLastDisconnectError { [weak self] error in
            DispatchQueue.main.async {
                guard let self, let error = error as NSError?, attempt == self.attempt,
                      self.state == "disconnected", self.lastError == nil else { return }
                let reason = Self.providerReason(error)
                // Сразу после обновления приложения iOS иногда не успевает зарегистрировать новое расширение,
                // и первый запуск падает с кодом 12, не дойдя до кода расширения. Один раз пробуем снова.
                if reason == nil, error.domain == NEVPNConnectionErrorDomain,
                   error.code == NEVPNConnectionError.pluginFailed.rawValue,
                   !self.reachedConnected, !self.retriedStart, Date().timeIntervalSince(self.startedAt) < 15 {
                    self.retriedStart = true
                    self.record("Расширение не запустилось (код 12), повторяю попытку")
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { self.retryStart(attempt) }
                    return
                }
                if let reason {
                    // причину назвало само расширение (общей папки может не быть, если приложение переподписано)
                    self.lastError = reason
                } else if error.domain == NEVPNConnectionErrorDomain, error.code == NEVPNConnectionError.pluginFailed.rawValue {
                    self.lastError = "Расширение подключения завершилось неожиданно (код 12). Попробуйте подключиться ещё раз."
                } else {
                    self.lastError = "\(error.localizedDescription) (\(error.domain), \(error.code))"
                }
                self.record("Разрыв соединения: \(error.domain), код \(error.code)\(Self.underlyingChain(error))")
                self.sink?(self.snapshot())
            }
        }
    }

    private func retryStart(_ attempt: UUID) {
        guard attempt == self.attempt, !userStopped, state == "disconnected" else { return }
        load { manager in
            guard attempt == self.attempt, !self.userStopped else { return }
            do {
                try manager.connection.startVPNTunnel()
                self.record("iOS приняла повторный запрос запуска")
                self.statusChanged()
            } catch {
                let error = error as NSError
                self.record("iOS отклонила повторный запуск (\(error.domain), код \(error.code)).")
                self.lastError = "Система не дала запустить VPN: \(error.localizedDescription) (\(error.domain), \(error.code))"
                self.sink?(self.snapshot())
            }
        }
    }

    /// Текст, который расширение передало вместе с ошибкой запуска, если iOS его сохранила.
    private static func providerReason(_ error: NSError) -> String? {
        var current: NSError? = error
        for _ in 0..<4 {
            guard let e = current else { return nil }
            if e.domain == "AstatVPN", !e.localizedDescription.isEmpty { return e.localizedDescription }
            current = e.userInfo[NSUnderlyingErrorKey] as? NSError
        }
        return nil
    }

    private static func underlyingChain(_ error: NSError) -> String {
        var parts: [String] = []
        var current = error.userInfo[NSUnderlyingErrorKey] as? NSError
        while let e = current, parts.count < 4 {
            parts.append("\(e.domain) \(e.code): \(e.localizedDescription)")
            current = e.userInfo[NSUnderlyingErrorKey] as? NSError
        }
        return parts.isEmpty ? "" : " (" + parts.joined(separator: " ← ") + ")"
    }

    private func askProvider(_ message: String, on session: NETunnelProviderSession, done: @escaping (Data?, String?) -> Void) {
        // И ответ, и тайм-аут завершают запрос на главной очереди.
        var pending: ((Data?, String?) -> Void)? = done
        let timeout = DispatchWorkItem {
            pending?(nil, "Истекло время ожидания ответа от расширения.")
            pending = nil
        }
        do {
            try session.sendProviderMessage(Data(message.utf8)) { reply in
                DispatchQueue.main.async {
                    timeout.cancel()
                    pending?(reply, reply == nil ? "iOS вернула пустой ответ от расширения." : nil)
                    pending = nil
                }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 2, execute: timeout)
        } catch {
            let error = error as NSError
            done(nil, "iOS отклонила запрос (\(error.domain), код \(error.code)).")
        }
    }

    private func readLogs(_ result: @escaping FlutterResult) {
        let attempt = self.attempt
        let sendResult: (Data?, String?) -> Void = { [self] data, error in
            let remote = data.map { String(decoding: $0, as: UTF8.self) } ?? ""
            if attempt == self.attempt && !remote.isEmpty { lastLog = remote }
            let local = AstatShared.readLog()
            let log = local.isEmpty ? lastLog : local
            let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
            var lines = ["Сборка \(version) · \(tunnelBundleId)"] + systemNotes
            if AstatShared.sharedContainer == nil { lines.append("В подписи приложения нет доступа к настроенной общей папке.") }
            if let error { lines.append(error) }
            if !log.isEmpty { lines.append(log) }
            if let lastError, !log.contains(lastError) { lines.append(lastError) }
            if trafficUnavailable && state == "connected" {
                lines.append("Расширение не вернуло счётчики трафика.")
            }
            result(lines.joined(separator: "\n"))
        }
        if let session = manager?.connection as? NETunnelProviderSession, session.status == .connected {
            askProvider("logs", on: session, done: sendResult)
        } else {
            sendResult(nil, nil)
        }
    }

    // MARK: настройка VPN в системе

    private var tunnelBundleId: String {
        if let url = Bundle.main.builtInPlugInsURL?.appendingPathComponent("Tunnel.appex"),
           let id = Bundle(url: url)?.bundleIdentifier { return id }
        return (Bundle.main.bundleIdentifier ?? "") + AstatShared.tunnelSuffix
    }

    /// Находит нашу настройку VPN среди сохранённых в системе или готовит новую (ещё не сохранённую).
    private func load(_ done: @escaping (NETunnelProviderManager) -> Void) {
        NETunnelProviderManager.loadAllFromPreferences { [weak self] managers, error in
            DispatchQueue.main.async {
                guard let self else { return }
                if let error = error as NSError? {
                    self.record("Не удалось прочитать системные настройки (\(error.domain), код \(error.code)).")
                }
                let found = managers?.first { ($0.protocolConfiguration as? NETunnelProviderProtocol)?.providerBundleIdentifier == self.tunnelBundleId }
                let manager = found ?? NETunnelProviderManager()
                self.manager = manager
                let saved = (manager.protocolConfiguration as? NETunnelProviderProtocol)?.providerConfiguration
                self.serverName = saved?["name"] as? String
                self.autoNames = saved?["autoNames"] as? [String: String] ?? [:]
                done(manager)
            }
        }
    }

    /// Сохраняет настройку VPN. При первом сохранении система спрашивает у человека разрешение.
    private func save(_ manager: NETunnelProviderManager, config: String?, name: String?, autoNames: [String: String] = [:], done: @escaping (Error?) -> Void) {
        let proto = (manager.protocolConfiguration as? NETunnelProviderProtocol) ?? NETunnelProviderProtocol()
        proto.providerBundleIdentifier = tunnelBundleId
        proto.serverAddress = "AstatVPN"
        if let config {
            proto.providerConfiguration = ["config": config, "name": name ?? "", "autoNames": autoNames]
        }
        manager.protocolConfiguration = proto
        manager.localizedDescription = "AstatVPN"
        manager.isEnabled = true
        manager.saveToPreferences { error in
            if let error {
                DispatchQueue.main.async { done(error) }
                return
            }
            // после сохранения настройку нужно перечитать, иначе запуск завершается ошибкой
            manager.loadFromPreferences { error in DispatchQueue.main.async { done(error) } }
        }
    }

    // MARK: вызовы из приложения

    private func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
        let args = call.arguments as? [String: Any] ?? [:]
        switch call.method {
        case "status":
            if state == "connected" { startTrafficTimer() }
            result(snapshot())
        case "prepare":
            systemNotes = []
            record("Подготовка подключения")
            load { manager in
                // настройка уже сохранена и разрешение дано
                if manager.protocolConfiguration != nil, manager.isEnabled {
                    result(true)
                    return
                }
                self.save(manager, config: nil, name: nil) { error in
                    guard let error else {
                        self.record("iOS сохранила настройки туннеля")
                        result(true)
                        return
                    }
                    let code = error as NSError
                    self.record("iOS отклонила настройку (\(code.domain), код \(code.code)).")
                    if (error as NSError).domain == NEVPNErrorDomain, (error as NSError).code == NEVPNError.configurationReadWriteFailed.rawValue {
                        // человек отказал в системном запросе
                        result(false)
                    } else {
                        result(FlutterError(code: "prepare", message: "Система не дала настроить VPN: \(error.localizedDescription)", details: nil))
                    }
                }
            }
        case "start":
            guard let config = args["config"] as? String, !config.isEmpty else {
                result(FlutterError(code: "config", message: "Нет конфигурации подключения", details: nil))
                return
            }
            let name = args["name"] as? String ?? ""
            let autoNames = args["autoNames"] as? [String: String] ?? [:]
            load { manager in
                self.save(manager, config: config, name: name, autoNames: autoNames) { error in
                    if let error {
                        let code = error as NSError
                        self.record("Сбой сохранения настроек (\(code.domain), код \(code.code)).")
                        result(FlutterError(code: "start", message: "Система не дала запустить VPN: \(error.localizedDescription)", details: nil))
                        return
                    }
                    self.serverName = name
                    self.autoNames = autoNames
                    self.autoTarget = nil
                    self.attempt = UUID()
                    self.startedAt = Date()
                    self.reachedConnected = false
                    self.retriedStart = false
                    self.userStopped = false
                    self.lastError = nil
                    self.lastLog = ""
                    self.hasTrafficSample = false
                    self.trafficUnavailable = false
                    self.nextTrafficRequest = .distantPast
                    self.rx = 0
                    self.tx = 0
                    try? FileManager.default.removeItem(at: AstatShared.logFile)
                    try? FileManager.default.removeItem(at: AstatShared.errorFile)
                    do {
                        try manager.connection.startVPNTunnel()
                        self.record("iOS приняла запрос запуска")
                        self.statusChanged()
                        result(nil)
                    } catch {
                        let error = error as NSError
                        self.record("iOS отклонила запуск (\(error.domain), код \(error.code)).")
                        let message = "Система не дала запустить VPN: \(error.localizedDescription) (\(error.domain), \(error.code))"
                        self.lastError = message
                        result(FlutterError(code: "start", message: message, details: nil))
                    }
                }
            }
        case "stop":
            userStopped = true
            manager?.connection.stopVPNTunnel()
            result(nil)
        case "ping":
            guard state == "disconnected" else {
                result(FlutterError(code: "busy", message: "Замер задержки работает при выключенном VPN", details: nil))
                return
            }
            let configs = args["configs"] as? [String] ?? []
            work.async {
                let delays = try? Core.ping(configs)
                DispatchQueue.main.async {
                    if let delays { result(delays) } else { result(FlutterError(code: "ping", message: "Не удалось измерить задержку", details: nil)) }
                }
            }
        case "apps":
            // выбор приложений для VPN есть только на Android
            result([[String: Any]]())
        case "openVpnSettings":
            result(false)
        case "deviceInfo":
            result(Self.deviceInfo())
        case "coreVersion":
            work.async {
                let version = Core.version()
                DispatchQueue.main.async { result(version) }
            }
        case "logs":
            readLogs(result)
        case "setLiveActivity":
            let enabled = (call.arguments as? [String: Any])?["enabled"] as? Bool ?? true
            UserDefaults.standard.set(enabled, forKey: Self.liveActivityKey)
            syncActivity()
            result(nil)
        default:
            result(FlutterMethodNotImplemented)
        }
    }

    private static func deviceInfo() -> [String: String] {
        let version = ProcessInfo.processInfo.operatingSystemVersion
        let os = "\(version.majorVersion).\(version.minorVersion)" + (version.patchVersion > 0 ? ".\(version.patchVersion)" : "")
        var size = 0
        // модель устройства: на iOS это hw.machine (iPhone16,1), на Mac — hw.model (Mac15,6)
        #if os(iOS)
        let key = "hw.machine"
        #else
        let key = "hw.model"
        #endif
        sysctlbyname(key, nil, &size, nil, 0)
        var buffer = [CChar](repeating: 0, count: max(size, 1))
        sysctlbyname(key, &buffer, &size, nil, 0)
        return ["model": String(cString: buffer), "osVersion": os]
    }
}
