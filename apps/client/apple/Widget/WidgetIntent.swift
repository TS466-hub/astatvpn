#if os(iOS)
import AppIntents
import Foundation
import NetworkExtension

/// Кнопка в виджете на рабочем столе: подключает по последнему выбранному серверу или отключает.
///
/// Виджеты не видят настроек VPN, поэтому кнопка сделана как LiveActivityIntent: такое действие система
/// выполняет в процессе приложения (запуская его в фоне, если нужно), как «Отключить» в Live Activity.
/// Файл входит и в приложение, и в расширение с виджетами.
@available(iOS 17.0, *)
struct ToggleVpnIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "Подключить или отключить VPN"
    static var isDiscoverable: Bool = false

    func perform() async throws -> some IntentResult {
        guard let manager = await AstatWidgetState.findManager() else { return .result() }
        let initial = manager.connection.status
        let stopping = initial == .connected || initial == .connecting || initial == .reasserting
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
