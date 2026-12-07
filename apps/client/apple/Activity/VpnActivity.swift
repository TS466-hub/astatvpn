#if os(iOS)
import ActivityKit
import AppIntents
import Foundation
import NetworkExtension

/// Live Activity «VPN подключён»: экран блокировки и Dynamic Island. Файл входит и в приложение,
/// и в расширение LiveActivity: ActivityKit сопоставляет их по имени типа.
@available(iOS 16.1, *)
struct AstatVpnAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        /// Что показать: имя сервера, у «Авто» — с выбранной страной («🇪🇺 Авто → 🇳🇱 Netherlands»).
        var server: String
        /// Начало подключения: секундомер на экране идёт сам, без обновлений из приложения.
        var since: Date
    }
}

extension Notification.Name {
    /// Кнопка «Отключить» в Live Activity: экран узнаёт, что отключил человек, а не сбой.
    static let astatVpnStopRequested = Notification.Name("shop.autohitech.astatvpn.stopRequested")
}

/// Кнопка «Отключить» в Live Activity. LiveActivityIntent система выполняет в процессе приложения
/// (запуская его в фоне, если нужно), поэтому здесь доступны настройки VPN.
@available(iOS 17.0, *)
struct StopVpnIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "Отключить VPN"
    static var isDiscoverable: Bool = false

    func perform() async throws -> some IntentResult {
        await MainActor.run { NotificationCenter.default.post(name: .astatVpnStopRequested, object: nil) }
        if let managers = try? await NETunnelProviderManager.loadAllFromPreferences() {
            for manager in managers where (manager.protocolConfiguration as? NETunnelProviderProtocol)?.providerBundleIdentifier?.hasSuffix(".tunnel") == true {
                manager.connection.stopVPNTunnel()
            }
        }
        for activity in Activity<AstatVpnAttributes>.activities {
            await activity.end(nil, dismissalPolicy: .immediate)
        }
        return .result()
    }
}
#endif
