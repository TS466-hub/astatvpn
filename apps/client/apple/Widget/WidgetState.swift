import Foundation
#if os(iOS)
import NetworkExtension
#endif
import WidgetKit

/// То, что показывают виджеты на рабочем столе. Пишут приложение и расширение туннеля, читает расширение виджетов.
///
/// iOS: файл в общей папке (группа приложения). Сами виджеты не видят настроек VPN: системные объекты VPN
/// доступны только приложению, поэтому состояние им передаётся этим файлом.
/// macOS: приложение не в песочнице и общей группы у него нет (подпись без команды разработчика), поэтому файл
/// лежит в ~/Library/Application Support/AstatVPN Widget, а виджету разрешено читать только эту папку.
struct AstatWidgetState: Codable, Equatable {
    /// connected, connecting, stopping или disconnected.
    var state: String
    /// Имя сервера; у «Авто» — с выбранной страной.
    var server: String
    /// Начало подключения, секунды с 1970 года.
    var since: Double?
    /// Можно ли подключиться прямо из виджета (настройка VPN сохранена, сервер выбран).
    var ready: Bool
    /// macOS: метка, без которой приложение не выполнит ссылку astatvpn://widget. Её знают только
    /// приложение и виджет, поэтому чужая страница в браузере не может отключить VPN ссылкой.
    var token: String?

    static let empty = AstatWidgetState(state: "disconnected", server: "", since: nil, ready: false, token: nil)

    var connected: Bool { state == "connected" }

    static var fileURL: URL? {
        #if os(macOS)
        // настоящая домашняя папка: в песочнице виджета NSHomeDirectory() указывает на его контейнер
        guard let pw = getpwuid(getuid()), let dir = pw.pointee.pw_dir else { return nil }
        return URL(fileURLWithPath: String(cString: dir), isDirectory: true)
            .appendingPathComponent("Library/Application Support/AstatVPN Widget/state.json")
        #else
        return AstatGroup.container?.appendingPathComponent("widget.json")
        #endif
    }

    static func load() -> AstatWidgetState? {
        guard let url = fileURL, let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(AstatWidgetState.self, from: data)
    }

    /// Записывает состояние и просит систему перерисовать виджеты, если оно изменилось.
    func save() {
        guard let url = Self.fileURL, Self.load() != self, let data = try? JSONEncoder().encode(self) else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard (try? data.write(to: url, options: .atomic)) != nil else { return }
        WidgetCenter.shared.reloadAllTimelines()
    }
}

#if os(iOS)
extension AstatWidgetState {
    /// Состояние по системной настройке VPN (только в приложении: виджетам она недоступна).
    init(manager: NETunnelProviderManager?) {
        let connection = manager?.connection
        let saved = (manager?.protocolConfiguration as? NETunnelProviderProtocol)?.providerConfiguration
        let config = saved?["config"] as? String ?? ""
        let state: String
        switch connection?.status {
        case .connected: state = "connected"
        case .connecting, .reasserting: state = "connecting"
        case .disconnecting: state = "stopping"
        default: state = "disconnected"
        }
        self.init(
            state: state,
            server: saved?["name"] as? String ?? "",
            since: state == "connected" ? (connection?.connectedDate ?? Date()).timeIntervalSince1970 : nil,
            ready: !config.isEmpty,
            token: nil
        )
    }

    /// Наша настройка VPN среди сохранённых в системе.
    static func findManager() async -> NETunnelProviderManager? {
        let managers = (try? await NETunnelProviderManager.loadAllFromPreferences()) ?? []
        return managers.first {
            ($0.protocolConfiguration as? NETunnelProviderProtocol)?.providerBundleIdentifier?.hasSuffix(".tunnel") == true
        }
    }
}

/// В приложении iOS: следит за состоянием VPN и передаёт его виджетам. Работает отдельно от экрана
/// (VpnChannel), поэтому виджеты обновляются, даже когда приложение запущено в фоне.
final class AstatWidgetSync {
    static let shared = AstatWidgetSync()
    private var observer: NSObjectProtocol?
    private var manager: NETunnelProviderManager?

    func start() {
        guard observer == nil else { return }
        observer = NotificationCenter.default.addObserver(forName: .NEVPNStatusDidChange, object: nil, queue: .main) { [weak self] _ in
            self?.refresh(reload: false)
        }
        // настройку VPN меняет экран (сохраняет новый сервер): при каждом обращении перечитываем
        NotificationCenter.default.addObserver(forName: .NEVPNConfigurationChange, object: nil, queue: .main) { [weak self] _ in
            self?.refresh(reload: true)
        }
        refresh(reload: true)
    }

    func refresh(reload: Bool) {
        if !reload, let manager {
            AstatWidgetState(manager: manager).save()
            return
        }
        Task { @MainActor in
            let manager = await AstatWidgetState.findManager()
            self.manager = manager
            AstatWidgetState(manager: manager).save()
        }
    }
}
#endif
