#if os(macOS)
import FlutterMacOS
#else
import Flutter
#endif
import Foundation

/// Канал astat/widget: экран передаёт виджетам на рабочем столе то, что знает только он.
/// macOS: состояние VPN (туннель держит служба, а с ней говорит экран) и список серверов.
/// iOS: только список серверов; состояние VPN пишут сами приложение и туннель (WidgetState.swift).
enum WidgetChannel {
    private static let tokenKey = "widget.token"

    /// Метка для ссылок astatvpn://widget: без неё приложение ссылку не выполнит (см. AstatWidgetState.token).
    static var token: String {
        if let saved = UserDefaults.standard.string(forKey: tokenKey), saved.count >= 32 { return saved }
        var bytes = [UInt8](repeating: 0, count: 16)
        guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else { return "" }
        let value = bytes.map { String(format: "%02x", $0) }.joined()
        UserDefaults.standard.set(value, forKey: tokenKey)
        return value
    }

    static func register(with messenger: FlutterBinaryMessenger) {
        FlutterMethodChannel(name: "astat/widget", binaryMessenger: messenger).setMethodCallHandler { call, result in
            let args = call.arguments as? [String: Any] ?? [:]
            switch call.method {
            case "token":
                result(token)
            case "update":
                #if os(macOS)
                let since = (args["since"] as? NSNumber)?.doubleValue ?? 0
                let picked = args["picked"] as? String
                AstatWidgetState(
                    state: args["state"] as? String ?? "disconnected",
                    server: args["server"] as? String ?? "",
                    picked: picked?.isEmpty == false ? picked : nil,
                    since: since > 0 ? since / 1000 : nil,
                    ready: args["ready"] as? Bool ?? false,
                    token: token
                ).save()
                #endif
                result(nil)
            case "configs":
                #if os(iOS)
                let items = (args["items"] as? [[String: Any]] ?? []).compactMap { item -> AstatWidgetConfigs.Item? in
                    guard let id = item["id"] as? String, let config = item["config"] as? String else { return nil }
                    return AstatWidgetConfigs.Item(id: id, name: item["name"] as? String ?? "", config: config,
                                                   autoNames: item["autoNames"] as? [String: String] ?? [:])
                }
                DispatchQueue.global(qos: .utility).async { AstatWidgetConfigs(items: items).save() }
                #endif
                result(nil)
            case "servers":
                let items = (args["items"] as? [[String: Any]] ?? []).compactMap { item -> AstatWidgetServers.Item? in
                    guard let id = item["id"] as? String, let name = item["name"] as? String else { return nil }
                    return AstatWidgetServers.Item(id: id, name: name, ping: (item["ping"] as? NSNumber)?.intValue)
                }
                AstatWidgetServers(items: items, selected: args["selected"] as? String, token: token).save()
                result(nil)
            default:
                result(FlutterMethodNotImplemented)
            }
        }
    }
}
