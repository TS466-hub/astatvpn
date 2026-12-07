import Foundation
import NetworkExtension
import os

/// Расширение системного VPN. Система отдаёт сюда все пакеты устройства, ядро Xray читает их прямо
/// из интерфейса туннеля. Локальных прокси и портов управления нет, как и на Android.
final class PacketTunnelProvider: NEPacketTunnelProvider {
    private static let tunnelAddress = "172.19.0.2"
    private let logger = Logger(subsystem: "shop.autohitech.astatvpn", category: "TunnelLifecycle")
    private var interfaceName: String?
    // счётчики интерфейса 32-битные: считаем приращения, чтобы не обнулиться на 4 ГБ
    private var lastIn: UInt32 = 0
    private var lastOut: UInt32 = 0
    private var totalIn: Int64 = 0
    private var totalOut: Int64 = 0
    private var trafficTimer: DispatchSourceTimer?
    /// Для виджетов: таблица «выход Авто → имя сервера» и последний показанный выбор.
    private var widgetAutoNames: [String: String] = [:]
    private var widgetAutoTag: String?
    private let trafficQueue = DispatchQueue(label: "astat.tunnel.traffic")

    override func startTunnel(options: [String: NSObject]?, completionHandler: @escaping (Error?) -> Void) {
        logger.notice("Starting the tunnel provider")
        try? FileManager.default.removeItem(at: AstatShared.errorFile)
        try? Data().write(to: AstatShared.logFile, options: .atomic)
        AstatShared.appendLog("Запуск расширения iOS")
        interfaceName = nil
        lastIn = 0
        lastOut = 0
        totalIn = 0
        totalOut = 0
        guard let proto = protocolConfiguration as? NETunnelProviderProtocol,
              let config = proto.providerConfiguration?["config"] as? String, !config.isEmpty
        else {
            completionHandler(fail("Нет конфигурации подключения. Откройте приложение и подключитесь заново."))
            return
        }

        let settings = NEPacketTunnelNetworkSettings(tunnelRemoteAddress: "127.0.0.1")
        settings.mtu = 1500
        let v4 = NEIPv4Settings(addresses: [Self.tunnelAddress], subnetMasks: ["255.255.255.252"])
        v4.includedRoutes = [NEIPv4Route.default()]
        settings.ipv4Settings = v4
        // IPv6 тоже заводим в туннель: иначе в сетях с IPv6 он шёл бы мимо VPN
        let v6 = NEIPv6Settings(addresses: ["fdfe:dcba:9876::2"], networkPrefixLengths: [126])
        v6.includedRoutes = [NEIPv6Route.default()]
        settings.ipv6Settings = v6
        // адрес внутри туннеля: запросы DNS перехватывает ядро и отправляет по своим правилам
        let dns = NEDNSSettings(servers: ["172.19.0.1"])
        dns.matchDomains = [""]
        settings.dnsSettings = dns

        setTunnelNetworkSettings(settings) { [weak self] error in
            guard let self else { return }
            if let error {
                let code = error as NSError
                self.logger.error("Applying tunnel settings failed: \(code.domain, privacy: .public) (\(code.code))")
                completionHandler(self.fail("Система не приняла настройки туннеля: \(error.localizedDescription)"))
                return
            }
            do {
                self.logger.notice("Network settings applied, starting the core")
                try self.startCore(config)
                self.logger.notice("Tunnel core started")
                AstatShared.appendLog("Ядро запущено, интерфейс \(self.interfaceName ?? "не определён")")
                // виджеты на рабочем столе: туннель могли включить из настроек iOS, без приложения
                self.widgetAutoNames = proto.providerConfiguration?["autoNames"] as? [String: String] ?? [:]
                self.widgetAutoTag = nil
                AstatWidgetState(state: "connected", server: proto.providerConfiguration?["name"] as? String ?? "",
                                 since: Date().timeIntervalSince1970, ready: true, token: nil).save()
                self.startTrafficWriter()
                completionHandler(nil)
            } catch {
                self.logger.error("Tunnel core startup failed; see the app journal")
                completionHandler(self.fail("Ядро не запустилось: \(error.localizedDescription)"))
            }
        }
    }

    override func stopTunnel(with reason: NEProviderStopReason, completionHandler: @escaping () -> Void) {
        logger.notice("Stopping the tunnel provider (reason \(reason.rawValue))")
        trafficTimer?.cancel()
        trafficTimer = nil
        if let file = AstatShared.trafficFile { try? FileManager.default.removeItem(at: file) }
        try? Core.call("stopXray")
        AstatShared.appendLog("Расширение остановлено (код iOS \(reason.rawValue))")
        var widget = AstatWidgetState.load() ?? .empty
        widget.state = "disconnected"
        widget.since = nil
        widget.save()
        completionHandler()
    }

    override func handleAppMessage(_ messageData: Data, completionHandler: ((Data?) -> Void)?) {
        switch String(decoding: messageData, as: UTF8.self) {
        case "traffic":
            if let problem = trafficQueue.sync(execute: { updateTraffic() }) {
                // пустой ответ iOS не отличает от сбоя: причину отдаём текстом, приложение запишет её в журнал
                completionHandler?(try? JSONSerialization.data(withJSONObject: ["error": problem]))
                return
            }
            var body: [String: Any] = ["rx": totalIn, "tx": totalOut]
            if let auto = Self.autoTarget() { body["auto"] = auto }
            completionHandler?(try? JSONSerialization.data(withJSONObject: body))
        case "logs":
            completionHandler?(Data(AstatShared.readLog(limit: 16 * 1024).utf8))
        default:
            completionHandler?(nil)
        }
    }

    private func startCore(_ config: String) throws {
        guard var json = try JSONSerialization.jsonObject(with: Data(config.utf8)) as? [String: Any] else {
            throw Core.Failure(message: "конфигурация повреждена")
        }
        // iOS иногда назначает адрес интерфейсу чуть позже, чем сообщает о применении настроек:
        // ждём до двух секунд, а не падаем с первой попытки.
        var found = Self.findTunnel()
        for _ in 0..<20 where found == nil {
            usleep(100_000)
            found = Self.findTunnel()
        }
        guard let tun = found else {
            throw Core.Failure(message: "не найден интерфейс туннеля")
        }
        interfaceName = tun.name
        guard let assets = Bundle.main.url(forResource: "geoip", withExtension: "dat")?.deletingLastPathComponent().path else {
            throw Core.Failure(message: "в приложении нет геобаз")
        }
        // уровень задаёт приложение (обычный или подробный), остальное в разделе log из конфигурации не берём
        let level = ((json["log"] as? [String: Any])?["loglevel"] as? String) == "info" ? "info" : "warning"
        json["log"] = ["loglevel": level, "access": "none", "error": AstatShared.logFile.path]
        json["env"] = ["xray.tun.fd": String(tun.fd), "xray.location.asset": assets]
        let body = try JSONSerialization.data(withJSONObject: json)
        try Core.call("runXray", payload: ["xrayJson": String(decoding: body, as: UTF8.self)])
    }

    /// Причина сбоя остаётся в общей папке: приложение покажет её человеку.
    private func fail(_ message: String) -> NSError {
        AstatShared.appendLog(message)
        try? message.write(to: AstatShared.errorFile, atomically: true, encoding: .utf8)
        // текст причины идёт и в саму ошибку: iOS отдаёт её приложению через fetchLastDisconnectError,
        // даже когда общей папки нет
        return NSError(domain: "AstatVPN", code: 1, userInfo: [NSLocalizedDescriptionKey: message,
                                                              NSLocalizedFailureReasonErrorKey: message])
    }

    /// Xray нужен дескриптор именно того utun, которому iOS назначила адрес этого туннеля.
    private static func findTunnel() -> (fd: Int32, name: String)? {
        let expectedAddress = inet_addr(tunnelAddress)
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0, let first = list else { return nil }
        defer { freeifaddrs(list) }
        var names = Set<String>()
        var cursor: UnsafeMutablePointer<ifaddrs>? = first
        while let entry = cursor {
            defer { cursor = entry.pointee.ifa_next }
            guard let address = entry.pointee.ifa_addr, address.pointee.sa_family == UInt8(AF_INET) else { continue }
            let ipv4 = UnsafeRawPointer(address).assumingMemoryBound(to: sockaddr_in.self).pointee
            if ipv4.sin_addr.s_addr == expectedAddress {
                names.insert(String(cString: entry.pointee.ifa_name))
            }
        }

        var candidates: [(fd: Int32, name: String)] = []
        var buffer = [CChar](repeating: 0, count: Int(IFNAMSIZ))
        for fd in Int32(0)...1024 {
            var length = socklen_t(buffer.count)
            // SYSPROTO_CONTROL = 2, UTUN_OPT_IFNAME = 2
            if getsockopt(fd, 2, 2, &buffer, &length) == 0 {
                let name = String(cString: buffer)
                if name.hasPrefix("utun") { candidates.append((fd, name)) }
            }
        }
        let matches = candidates.filter { names.contains($0.name) }
        if let match = matches.first, matches.allSatisfy({ $0.name == match.name }) { return match }
        // Если iOS не показала адрес, допустим только единственный доступный utun.
        return names.isEmpty && candidates.count == 1 ? candidates.first : nil
    }

    /// Раз в секунду пишет счётчики в общую папку: приложение читает их оттуда.
    private func startTrafficWriter() {
        trafficTimer?.cancel()
        guard let file = AstatShared.trafficFile else { return }
        let started = Date().timeIntervalSince1970
        let timer = DispatchSource.makeTimerSource(queue: trafficQueue)
        timer.schedule(deadline: .now(), repeating: 1, leeway: .milliseconds(200))
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            var body: [String: Any] = ["started": started, "at": Date().timeIntervalSince1970]
            if let problem = self.updateTraffic() {
                body["error"] = problem
            } else {
                body["rx"] = self.totalIn
                body["tx"] = self.totalOut
            }
            let auto = Self.autoTarget()
            if let auto { body["auto"] = auto }
            if let data = try? JSONSerialization.data(withJSONObject: body) { try? data.write(to: file, options: .atomic) }
            self.updateWidgetPick(auto)
        }
        trafficTimer = timer
        timer.resume()
    }

    /// Виджеты показывают, какую страну выбрало «Авто»: пишем, только когда выбор сменился.
    private func updateWidgetPick(_ tag: String?) {
        guard tag != widgetAutoTag, var widget = AstatWidgetState.load(), widget.connected else { return }
        widgetAutoTag = tag
        widget.picked = tag.flatMap { widgetAutoNames[$0] }
        widget.save()
    }

    /// Какой выход сейчас выбрал балансировщик «Авто» из подписки (тег вида proxy-1). nil — «Авто» нет.
    private static func autoTarget() -> String? {
        let data = (try? Core.call("balancerTarget", payload: ["tag": "auto"]))?["data"] as? [String: Any]
        guard let target = data?["target"] as? String, !target.isEmpty else { return nil }
        return target
    }

    /// Обновляет счётчики. Возвращает причину, если прочитать их не удалось.
    private func updateTraffic() -> String? {
        guard let name = interfaceName else { return "интерфейс туннеля не определён" }
        if let (rx, tx) = Self.counters64(name) {
            // Обычному процессу система отдаёт эти счётчики усечёнными до 32 бит (и округлёнными до 1 КБ),
            // поэтому, как и в getifaddrs, считаем приращения по модулю 2^32.
            totalIn += Int64(UInt32(truncatingIfNeeded: rx) &- lastIn)
            totalOut += Int64(UInt32(truncatingIfNeeded: tx) &- lastOut)
            lastIn = UInt32(truncatingIfNeeded: rx)
            lastOut = UInt32(truncatingIfNeeded: tx)
            return nil
        }
        // запасной путь: 32-битные счётчики из getifaddrs
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0, let first = list else { return "getifaddrs: ошибка \(errno)" }
        defer { freeifaddrs(list) }
        var cursor: UnsafeMutablePointer<ifaddrs>? = first
        while let entry = cursor {
            defer { cursor = entry.pointee.ifa_next }
            guard let address = entry.pointee.ifa_addr, address.pointee.sa_family == UInt8(AF_LINK),
                  String(cString: entry.pointee.ifa_name) == name, let raw = entry.pointee.ifa_data
            else { continue }
            let data = raw.assumingMemoryBound(to: if_data.self).pointee
            // для интерфейса туннеля «входящие» — то, что ядро отдало устройству (загрузка)
            totalIn += Int64(data.ifi_ibytes &- lastIn)
            totalOut += Int64(data.ifi_obytes &- lastOut)
            lastIn = data.ifi_ibytes
            lastOut = data.ifi_obytes
            return nil
        }
        return "iOS не дала счётчики интерфейса \(name)"
    }

    /// Счётчики интерфейса из таблицы маршрутизации (sysctl NET_RT_IFLIST2, if_msghdr2): 64 бита.
    private static func counters64(_ name: String) -> (UInt64, UInt64)? {
        let index = if_nametoindex(name)
        guard index != 0 else { return nil }
        var mib: [Int32] = [CTL_NET, PF_ROUTE, 0, 0, NET_RT_IFLIST2, Int32(index)]
        var length = 0
        guard sysctl(&mib, UInt32(mib.count), nil, &length, nil, 0) == 0, length > 0 else { return nil }
        var buffer = [UInt8](repeating: 0, count: length)
        guard sysctl(&mib, UInt32(mib.count), &buffer, &length, nil, 0) == 0 else { return nil }
        return buffer.withUnsafeBytes { raw -> (UInt64, UInt64)? in
            var offset = 0
            while offset + MemoryLayout<if_msghdr>.size <= length {
                let header = raw.loadUnaligned(fromByteOffset: offset, as: if_msghdr.self)
                guard header.ifm_msglen > 0 else { return nil }
                if header.ifm_type == 0x12, // RTM_IFINFO2 (net/route.h, в SDK iOS нет)
                   offset + MemoryLayout<if_msghdr2>.size <= length {
                    let message = raw.loadUnaligned(fromByteOffset: offset, as: if_msghdr2.self)
                    if message.ifm_index == UInt16(index) {
                        return (message.ifm_data.ifi_ibytes, message.ifm_data.ifi_obytes)
                    }
                }
                offset += Int(header.ifm_msglen)
            }
            return nil
        }
    }
}
