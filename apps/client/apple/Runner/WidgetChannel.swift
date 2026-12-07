#if os(macOS)
import FlutterMacOS
import Foundation

/// macOS: экран передаёт виджетам состояние VPN (его знает только приложение: туннель держит служба,
/// а с ней говорит экран). Канал astat/widget.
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
            switch call.method {
            case "token":
                result(token)
            case "update":
                let args = call.arguments as? [String: Any] ?? [:]
                let since = (args["since"] as? NSNumber)?.doubleValue ?? 0
                AstatWidgetState(
                    state: args["state"] as? String ?? "disconnected",
                    server: args["server"] as? String ?? "",
                    since: since > 0 ? since / 1000 : nil,
                    ready: args["ready"] as? Bool ?? false,
                    token: token
                ).save()
                result(nil)
            default:
                result(FlutterMethodNotImplemented)
            }
        }
    }
}
#endif
