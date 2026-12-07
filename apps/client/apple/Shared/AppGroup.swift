import Foundation

/// Общая папка приложения, расширения туннеля, Live Activity и виджетов. Без LibXray: файл входит и в виджеты.
enum AstatGroup {
    /// Окончания идентификаторов расширений: идентификатор приложения с этим окончанием.
    static let extensionSuffixes = [".tunnel", ".activity"]

    /// Общая папка приложения и расширения. Идентификатор группы задан в Info.plist (ключ AstatAppGroup),
    /// потому что на iOS и macOS он записывается по-разному.
    ///
    /// Приложение бывает переподписано чужим сертификатом (с другим идентификатором и другой группой).
    /// Тогда группы из Info.plist в подписи нет, и без запасных вариантов приложение не видит ни журнала,
    /// ни причины сбоя расширения. Поэтому пробуем ещё группы из встроенного профиля подписи и
    /// `group.<идентификатор приложения>`, которую обычно создают сервисы переподписи.
    static let container: URL? = {
        for group in groupCandidates() {
            if let url = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group),
               canWrite(url) {
                return url
            }
        }
        return nil
    }()

    static func groupCandidates() -> [String] {
        var groups: [String] = []
        func add(_ group: String?) {
            guard let group, group.count > 6, !group.hasPrefix("."), !group.contains("*"), !groups.contains(group) else { return }
            groups.append(group)
        }
        add(Bundle.main.object(forInfoDictionaryKey: "AstatAppGroup") as? String)
        provisionedGroups().forEach(add)
        if let id = Bundle.main.bundleIdentifier {
            // у расширений (туннель, Live Activity и виджеты) идентификатор — идентификатор приложения с окончанием
            let suffix = extensionSuffixes.first { id.hasSuffix($0) }
            add("group." + (suffix.map { String(id.dropLast($0.count)) } ?? id))
        }
        return groups
    }

    /// Группы, разрешённые профилем подписи (embedded.mobileprovision). Расширение лежит в PlugIns
    /// внутри приложения: у него свой профиль, но на всякий случай смотрим и профиль приложения.
    private static func provisionedGroups() -> [String] {
        var urls = [Bundle.main.bundleURL.appendingPathComponent("embedded.mobileprovision")]
        if Bundle.main.bundleURL.pathExtension == "appex" {
            urls.append(Bundle.main.bundleURL.deletingLastPathComponent().deletingLastPathComponent()
                .appendingPathComponent("embedded.mobileprovision"))
        }
        var result: [String] = []
        for url in urls {
            guard let data = try? Data(contentsOf: url),
                  let start = data.range(of: Data("<?xml".utf8)),
                  let end = data.range(of: Data("</plist>".utf8), in: start.lowerBound..<data.endIndex),
                  let plist = try? PropertyListSerialization.propertyList(from: data[start.lowerBound..<end.upperBound], format: nil) as? [String: Any],
                  let entitlements = plist["Entitlements"] as? [String: Any],
                  let groups = entitlements["com.apple.security.application-groups"] as? [String]
            else { continue }
            result += groups
        }
        return result
    }

    private static func canWrite(_ url: URL) -> Bool {
        let probe = url.appendingPathComponent(".astat-probe")
        guard (try? Data().write(to: probe)) != nil else { return false }
        try? FileManager.default.removeItem(at: probe)
        return true
    }
}
