#if os(iOS)
import AppIntents
import Foundation
import NetworkExtension

/// Кнопка в виджете на рабочем столе: подключает по последнему выбранному серверу или отключает.
///
/// Виджеты не видят настроек VPN, поэтому кнопка сделана как LiveActivityIntent: такое действие система
/// выполняет в процессе приложения (запуская его в фоне, если нужно), как «Отключить» в Live Activity.
/// Файл входит и в приложение, и в расширение с виджетами.
extension Notification.Name {
    /// Сервер сменили из виджета: экран перечитывает настройку VPN (VpnChannel).
    static let astatVpnServerChanged = Notification.Name("shop.autohitech.astatvpn.serverChanged")
}

/// Сервер в списке большого виджета: подключает к нему сразу, без приложения. Конфигурацию заранее
/// передало приложение (AstatWidgetConfigs). Выполняется в процессе приложения, как ToggleVpnIntent.
@available(iOS 17.0, *)
struct ConnectServerIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "Подключиться к серверу"
    static var isDiscoverable: Bool = false

    @Parameter(title: "Сервер") var serverId: String

    init() {}
    init(serverId: String) { self.serverId = serverId }

    func perform() async throws -> some IntentResult {
        guard let item = AstatWidgetConfigs.load()?.items.first(where: { $0.id == serverId }),
              let manager = await AstatWidgetState.findManager(),
              let proto = manager.protocolConfiguration as? NETunnelProviderProtocol else { return .result() }
        // выбор и «подключение…» видны в виджете сразу
        if var servers = AstatWidgetServers.load() {
            servers.selected = serverId
            servers.save()
        }
        AstatWidgetState(state: "connecting", server: item.name, since: nil, ready: true, token: nil).save()

        let wasActive = [.connected, .connecting, .reasserting].contains(manager.connection.status)
        if wasActive {
            await MainActor.run { NotificationCenter.default.post(name: .astatVpnStopRequested, object: nil) }
            manager.connection.stopVPNTunnel()
            for _ in 0..<40 where ![.disconnected, .invalid].contains(manager.connection.status) {
                try? await Task.sleep(nanoseconds: 125_000_000)
            }
        }
        proto.providerConfiguration = ["config": item.config, "name": item.name, "autoNames": item.autoNames]
        manager.protocolConfiguration = proto
        manager.isEnabled = true
        try? await manager.saveToPreferences()
        try? await manager.loadFromPreferences()
        await MainActor.run { NotificationCenter.default.post(name: .astatVpnServerChanged, object: nil) }
        try? manager.connection.startVPNTunnel()
        for _ in 0..<60 {
            let status = manager.connection.status
            if status == .connected || status == .disconnected || status == .invalid { break }
            try? await Task.sleep(nanoseconds: 250_000_000)
        }
        AstatWidgetState(manager: manager).save()
        return .result()
    }
}

@available(iOS 17.0, *)
struct ToggleVpnIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "Подключить или отключить VPN"
    static var isDiscoverable: Bool = false

    func perform() async throws -> some IntentResult {
        guard let manager = await AstatWidgetState.findManager() else { return .result() }
        let initial = manager.connection.status
        let stopping = initial == .connected || initial == .connecting || initial == .reasserting
        // сразу показываем в виджете, что нажатие принято: система переключает VPN секунду-две
        var shown = AstatWidgetState(manager: manager)
        shown.state = stopping ? "stopping" : "connecting"
        shown.since = nil
        shown.save()
        switch initial {
        case .connected, .connecting, .reasserting:
            // экран (если открыт) узнаёт, что отключил человек, а не сбой
            await MainActor.run { NotificationCenter.default.post(name: .astatVpnStopRequested, object: nil) }
            manager.connection.stopVPNTunnel()
        case .disconnected, .invalid:
            // настройку могли выключить, включив другой VPN: включаем обратно, как при подключении из приложения
            if !manager.isEnabled {
                manager.isEnabled = true
                try? await manager.saveToPreferences()
                try? await manager.loadFromPreferences()
            }
            try? manager.connection.startVPNTunnel()
        default:
            break
        }
        // ждём, пока система закончит переключение, и сразу показываем итог в виджете
        for _ in 0..<60 {
            AstatWidgetState(manager: manager).save()
            let status = manager.connection.status
            // сразу после запроса система ещё показывает прежнее состояние: ждём итога в нужную сторону
            if stopping ? (status == .disconnected || status == .invalid) : status == .connected { break }
            try? await Task.sleep(nanoseconds: 250_000_000)
        }
        AstatWidgetState(manager: manager).save()
        return .result()
    }
}
#endif
