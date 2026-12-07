import SwiftUI
import WidgetKit

/// Виджеты на рабочем столе iOS и macOS: маленький, средний и большой. Состояние VPN, сервер, время
/// подключения и кнопка. Стиль как у баннера «подключено»: чёрный фон, моноширинный шрифт, зелёный акцент.
///
/// Кнопка на iOS 17+ — ToggleVpnIntent (выполняется в приложении). На macOS кнопка — ссылка
/// astatvpn://widget: приложение получает её и переключает VPN через свою службу.
struct AstatHomeWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "AstatVPN", provider: HomeProvider()) { entry in
            FamilyReader { HomeWidgetView(entry: entry, family: $0) }
        }
        .configurationDisplayName("AstatVPN")
        .description("Состояние VPN и кнопка подключения.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

struct HomeEntry: TimelineEntry {
    let date: Date
    /// nil — состояние неизвестно: приложение ещё не запускалось или общей папки нет (переподписанное приложение).
    let state: AstatWidgetState?
    /// Список серверов для большого виджета; nil — приложение его ещё не передало.
    var servers: AstatWidgetServers? = nil

    /// Поворот глобуса в большом виджете: от времени, чтобы после обновления расписания он не прыгал назад.
    var rotation: Double { (date.timeIntervalSince1970 / HomeProvider.frameStep).rounded() * 0.13 }
    /// Фаза пульса вокруг глобуса (подключено), 0…1.
    var pulse: Double { ((date.timeIntervalSince1970 / HomeProvider.frameStep).rounded() / 4).truncatingRemainder(dividingBy: 1) }
}

struct HomeProvider: TimelineProvider {
    /// Шаг кадров глобуса. Непрерывной анимации у виджетов нет: глобус поворачивается кадрами расписания.
    static let frameStep: TimeInterval = 2
    /// Сколько кадров отдаём за раз (полторы минуты). Длинное расписание iOS обсчитывает долго: виджет
    /// тогда обновлялся с задержкой и временами показывал серую заглушку. После последнего кадра глобус
    /// стоит, пока система не запросит расписание снова (она ограничивает, как часто).
    static let frameCount = 45

    func placeholder(in context: Context) -> HomeEntry {
        // заглушку iOS показывает, пока ждёт расписание: рисуем в ней настоящее состояние, а не пустое
        HomeEntry(date: Date(), state: AstatWidgetState.load() ?? .empty, servers: AstatWidgetServers.load())
    }

    func getSnapshot(in context: Context, completion: @escaping (HomeEntry) -> Void) {
        guard context.isPreview else {
            completion(HomeEntry(date: Date(), state: AstatWidgetState.load(), servers: AstatWidgetServers.load()))
            return
        }
        // в галерее виджетов показываем пример подключённого состояния
        completion(HomeEntry(date: Date(), state: .sample, servers: .sample))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<HomeEntry>) -> Void) {
        let state = AstatWidgetState.load()
        let servers = AstatWidgetServers.load()
        let now = Date()
        // Обновляет виджеты тот, кто меняет состояние (приложение, туннель, кнопка). Промежуточное
        // состояние на всякий случай перепроверяем позже, чтобы «подключение…» не висело вечно.
        let busy = state?.state == "connecting" || state?.state == "stopping"
        guard context.family == .systemLarge else {
            let policy: TimelineReloadPolicy = busy ? .after(now.addingTimeInterval(20)) : .never
            completion(Timeline(entries: [HomeEntry(date: now, state: state, servers: servers)], policy: policy))
            return
        }
        // большой виджет: кадры вращающегося глобуса
        let start = Date(timeIntervalSince1970: (now.timeIntervalSince1970 / Self.frameStep).rounded(.down) * Self.frameStep)
        let count = busy ? 10 : Self.frameCount
        let entries = (0..<count).map {
            HomeEntry(date: start.addingTimeInterval(Double($0) * Self.frameStep), state: state, servers: servers)
        }
        completion(Timeline(entries: entries, policy: .atEnd))
    }
}

extension AstatWidgetState {
    static let sample = AstatWidgetState(state: "connected", server: "🇪🇺 Авто", picked: "🇳🇱 Netherlands",
                                         since: Date().addingTimeInterval(-754).timeIntervalSince1970, ready: true, token: nil)
}

extension AstatWidgetServers {
    static let sample = AstatWidgetServers(items: [
        Item(id: "a", name: "🇪🇺 Авто", ping: nil),
        Item(id: "nl", name: "🇳🇱 Netherlands", ping: 48),
        Item(id: "nlh", name: "🇳🇱 Netherlands · Hysteria2", ping: 52),
        Item(id: "de", name: "🇩🇪 Germany", ping: 61),
        Item(id: "deh", name: "🇩🇪 Germany · Hysteria2", ping: 64),
        Item(id: "fi", name: "🇫🇮 Finland", ping: 83),
        Item(id: "nlb", name: "🇳🇱 Обход БС", ping: 140),
        Item(id: "fib", name: "🇫🇮 Обход БС", ping: -1),
    ], selected: "a", token: nil)
}

/// Короткое имя сервера для тесных мест: флаг и код страны, протокол — сокращением.
/// «🇳🇱 Netherlands · Hysteria2» → флаг 🇳🇱 и «NL·HY2», «🇪🇺 Авто» → 🇪🇺 и «АВТО».
struct ShortServer {
    let flag: String
    let label: String

    init(_ name: String) {
        let scalars = Array(name.unicodeScalars)
        var flag = "", code = ""
        // флаг — две «региональные буквы» подряд; из них же получается код страны
        let regional: (Unicode.Scalar) -> Bool = { (0x1F1E6...0x1F1FF).contains($0.value) }
        if let i = scalars.indices.first(where: { regional(scalars[$0]) }), i + 1 < scalars.count, regional(scalars[i + 1]) {
            flag = String(String.UnicodeScalarView(scalars[i...i + 1]))
            code = scalars[i...i + 1].compactMap { Unicode.Scalar($0.value - 0x1F1E6 + 65) }.map(String.init).joined()
        }
        let lower = name.lowercased()
        var label: String
        if lower.contains("авто") || lower.contains("auto") {
            label = "АВТО"
        } else if !code.isEmpty {
            label = code
            if lower.contains("hysteria") { label += "·HY2" }
            if lower.contains("обход") { label += "·БС" }
        } else {
            // без флага: первое слово, укороченное
            let word = name.split(separator: " ").first.map(String.init) ?? name
            label = String(word.prefix(8)).uppercased()
        }
        self.flag = flag
        self.label = label
    }
}

private enum Palette {
    static let ok = Color(red: 0x4A / 255, green: 0xDE / 255, blue: 0x80 / 255)
    static let text = Color.white
    static let muted = Color(white: 0.6)
    static let dim = Color(white: 0.33)
    static let border = Color(white: 0.2)
}

private func mono(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
    .system(size: size, weight: weight, design: .monospaced)
}

/// Имя сервера обычным шрифтом: в моноширинном флаги стран распадаются на буквы.
private func sans(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
    .system(size: size, weight: weight)
}

/// Передаёт размер виджета в вид явно: так вид можно нарисовать и вне WidgetKit (снимки для проверки).
private struct FamilyReader<Content: View>: View {
    @Environment(\.widgetFamily) private var family
    let content: (WidgetFamily) -> Content
    var body: some View { content(family) }
}

struct HomeWidgetView: View {
    let entry: HomeEntry
    let family: WidgetFamily

    private var state: AstatWidgetState? { entry.state }
    private var connected: Bool { state?.connected == true }
    private var small: Bool { family == .systemSmall }

    private var statusText: String {
        switch state?.state {
        case nil: return "○ AstatVPN"
        case "connected": return "● ПОДКЛЮЧЕНО"
        case "connecting": return "◌ ПОДКЛЮЧЕНИЕ…"
        case "stopping": return "◌ ОТКЛЮЧЕНИЕ…"
        default: return "○ ОТКЛЮЧЕНО"
        }
    }

    private var serverText: String {
        guard let state else { return "AstatVPN" }
        return state.server.isEmpty ? "Сервер не выбран" : state.displayServer
    }

    var body: some View {
        content
            .legacyPadding(small ? 14 : 16)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .widgetBackground(Color.black)
            .environment(\.colorScheme, .dark)
            // без этого iOS, пока готовит новое расписание, рисует вместо текста серые плашки
            .unredacted()
    }

    @ViewBuilder private var content: some View {
        switch family {
        case .systemSmall:
            VStack(alignment: .leading, spacing: 0) {
                Text("ASTAT VPN").font(mono(11, .bold)).foregroundColor(Palette.muted)
                Text(statusText)
                    .font(mono(12, .bold))
                    .foregroundColor(connected ? Palette.ok : Palette.muted)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .padding(.top, 8)
                if let state, !state.server.isEmpty {
                    // к чему подключено: флаг и код страны, у «Авто» — и выбранная страна
                    shortLine(state)
                        .foregroundColor(connected ? Palette.text : Palette.muted)
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                        .padding(.top, 5)
                }
                if connected, let since = state?.since {
                    WidgetTimer(since: since, size: 16).padding(.top, 3)
                }
                Spacer(minLength: 4)
                ToggleButton(state: state, compact: true)
            }
        case .systemLarge:
            VStack(alignment: .leading, spacing: 0) {
                header
                HStack(alignment: .center, spacing: 10) {
                    Text(WidgetGlobe.frame(rotation: entry.rotation, cols: 29, rows: 15, pulse: connected ? entry.pulse : nil))
                        .font(mono(8, .bold))
                        .lineLimit(15)
                        .minimumScaleFactor(0.5)
                        .foregroundColor(connected ? Palette.ok : Palette.dim)
                        .frame(width: 140, height: 146)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("СЕРВЕР").font(mono(9, .bold)).foregroundColor(Palette.dim)
                        Text(state.map { $0.server.isEmpty ? "Не выбран" : $0.server } ?? "AstatVPN")
                            .font(sans(15, .semibold))
                            .foregroundColor(connected ? Palette.text : Palette.muted)
                            .lineLimit(2)
                            .minimumScaleFactor(0.7)
                        if connected, let picked = state?.picked, !picked.isEmpty {
                            Text("→ \(picked)").font(sans(13)).foregroundColor(Palette.muted).lineLimit(1).minimumScaleFactor(0.7)
                        }
                        if connected, let since = state?.since {
                            WidgetTimer(since: since, size: 17).padding(.top, 2)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.vertical, 4)
                Rectangle().fill(Palette.border).frame(height: 1)
                ServerList(servers: entry.servers, current: entry.servers?.selected, canConnect: state?.ready == true)
                    .padding(.top, 8)
                Spacer(minLength: 6)
                ToggleButton(state: state, compact: false)
            }
        default:
            VStack(alignment: .leading, spacing: 0) {
                header
                Rectangle().fill(Palette.border).frame(height: 1).padding(.top, 8)
                Spacer(minLength: 6)
                serverRow
                Spacer(minLength: 6)
                ToggleButton(state: state, compact: false)
            }
        }
    }

    /// «🇪🇺 АВТО → 🇳🇱 NL»: флаги обычным шрифтом (в моноширинном распадаются на буквы), остальное моноширинным.
    private func shortLine(_ state: AstatWidgetState) -> Text {
        var line = shortText(ShortServer(state.server), size: 13)
        if connected, let picked = state.picked, !picked.isEmpty {
            line = line + Text(" → ").font(mono(13, .bold)) + shortText(ShortServer(picked), size: 13)
        }
        return line
    }

    private var header: some View {
        HStack {
            Text("ASTAT VPN").font(mono(11, .bold)).foregroundColor(Palette.muted)
            Spacer(minLength: 8)
            Text(statusText)
                .font(mono(11, .bold))
                .foregroundColor(connected ? Palette.ok : Palette.muted)
                .lineLimit(1)
        }
    }

    private var serverRow: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(serverText)
                .font(sans(16, .semibold))
                .foregroundColor(state?.state == "disconnected" ? Palette.muted : Palette.text)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Spacer(minLength: 8)
            if connected, let since = state?.since {
                WidgetTimer(since: since, size: 17).frame(width: 96, alignment: .trailing)
            }
        }
    }
}

private func shortText(_ short: ShortServer, size: CGFloat) -> Text {
    let label = Text(short.label).font(mono(size, .bold))
    return short.flag.isEmpty ? label : Text(short.flag + " ").font(sans(size)) + label
}

/// Серверы подписки в две колонки: нажатие открывает приложение и подключает к серверу.
private struct ServerList: View {
    let servers: AstatWidgetServers?
    let current: String?
    /// Настройка VPN уже есть: к серверу можно подключиться прямо из виджета.
    let canConnect: Bool
    static let limit = 10

    var body: some View {
        if let servers, !servers.items.isEmpty {
            let items = Array(servers.items.prefix(Self.limit))
            let half = (items.count + 1) / 2
            HStack(alignment: .top, spacing: 12) {
                column(Array(items[..<half]), token: servers.token)
                column(Array(items[half...]), token: servers.token)
            }
        } else {
            Text("Откройте приложение, чтобы здесь появились серверы")
                .font(mono(10))
                .foregroundColor(Palette.dim)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func column(_ items: [AstatWidgetServers.Item], token: String?) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(items, id: \.id) { item in row(item, token: token) }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    @ViewBuilder private func row(_ item: AstatWidgetServers.Item, token: String?) -> some View {
        let selected = item.id == current
        let face = HStack(spacing: 4) {
            Text(selected ? "●" : "○").font(mono(9, .bold)).foregroundColor(selected ? Palette.ok : Palette.dim)
            shortText(ShortServer(item.name), size: 11)
                .foregroundColor(selected ? Palette.text : Palette.muted)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Spacer(minLength: 2)
            Text(pingText(item.ping)).font(mono(9)).foregroundColor(Palette.dim).lineLimit(1)
        }
        .contentShape(Rectangle())
        #if SNAPSHOT
        face
        #elseif os(iOS)
        if #available(iOS 17.0, *), canConnect {
            Button(intent: ConnectServerIntent(serverId: item.id)) { face }.buttonStyle(.plain)
        } else {
            Link(destination: Self.url(item.id, token: token)) { face }
        }
        #else
        Link(destination: Self.url(item.id, token: token)) { face }
        #endif
    }

    private func pingText(_ ping: Int?) -> String {
        guard let ping else { return "" }
        return ping < 0 ? "нет" : "\(ping)"
    }

    static func url(_ id: String, token: String?) -> URL {
        var parts = URLComponents()
        parts.scheme = "astatvpn"
        parts.host = "widget"
        parts.queryItems = [URLQueryItem(name: "do", value: "server"), URLQueryItem(name: "id", value: id),
                            URLQueryItem(name: "t", value: token ?? "")]
        return parts.url ?? URL(string: "astatvpn://widget")!
    }
}

/// Секундомер подключения: система сама обновляет его раз в секунду.
private struct WidgetTimer: View {
    let since: Double
    let size: CGFloat
    var body: some View {
        Text(timerInterval: Date(timeIntervalSince1970: since)...Date.distantFuture, countsDown: false)
            .font(mono(size, .semibold))
            .monospacedDigit()
            .foregroundColor(Palette.ok)
    }
}

/// Кнопка подключения. Если подключиться из виджета нельзя (нет сохранённого сервера), нажатие открывает приложение.
private struct ToggleButton: View {
    let state: AstatWidgetState?
    let compact: Bool

    private var connected: Bool { state?.connected == true }

    private var label: String {
        switch state?.state {
        case nil: return compact ? "[ ВКЛ/ВЫКЛ ]" : "[ ПОДКЛЮЧИТЬ / ОТКЛЮЧИТЬ ]"
        case "connected": return compact ? "[ ВЫКЛ ]" : "[ ОТКЛЮЧИТЬ ]"
        case "connecting": return compact ? "[ ОТМЕНА ]" : "[ ОТМЕНИТЬ ]"
        case "stopping": return "[ … ]"
        default:
            if state?.ready != true { return compact ? "[ ОТКРЫТЬ ]" : "[ ОТКРЫТЬ ПРИЛОЖЕНИЕ ]" }
            return compact ? "[ ВКЛ ]" : "[ ПОДКЛЮЧИТЬ ]"
        }
    }

    /// Нужно ли сначала открыть приложение: выбрать сервер или дать разрешение на VPN.
    private var needsApp: Bool { state?.state == "disconnected" && state?.ready != true }

    private var face: some View {
        Text(label)
            .font(mono(compact ? 13 : 14, .bold))
            .foregroundColor(connected ? Palette.ok : Palette.text)
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            .frame(maxWidth: .infinity)
            .padding(.vertical, compact ? 9 : 11)
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(connected ? Palette.ok : Palette.text, lineWidth: 1))
            .contentShape(Rectangle())
    }

    var body: some View {
        #if SNAPSHOT
        // снимки для проверки вида (ImageRenderer не рисует ссылки и кнопки)
        face
        #elseif os(macOS)
        if needsApp {
            Link(destination: URL(string: "astatvpn://widget?do=open")!) { face }
        } else {
            Link(destination: Self.toggleURL(token: state?.token)) { face }
        }
        #else
        if #available(iOS 17.0, *), !needsApp {
            Button(intent: ToggleVpnIntent()) { face }.buttonStyle(.plain)
        } else {
            // без кнопки нажатие на виджет открывает приложение
            face
        }
        #endif
    }

    #if os(macOS)
    static func toggleURL(token: String?) -> URL {
        var parts = URLComponents()
        parts.scheme = "astatvpn"
        parts.host = "widget"
        parts.queryItems = [URLQueryItem(name: "do", value: "toggle"), URLQueryItem(name: "t", value: token ?? "")]
        return parts.url ?? URL(string: "astatvpn://widget")!
    }
    #endif
}

private extension View {
    /// С iOS 17 и macOS 14 поля вокруг виджета задаёт система; на iOS 16 — свои.
    @ViewBuilder func legacyPadding(_ value: CGFloat) -> some View {
        if #available(iOS 17.0, macOS 14.0, *) {
            self
        } else {
            padding(value)
        }
    }

    /// Фон виджета: с iOS 17 и macOS 14 его задают через containerBackground, иначе система рисует свой.
    @ViewBuilder func widgetBackground(_ color: Color) -> some View {
        if #available(iOS 17.0, macOS 14.0, *) {
            containerBackground(for: .widget) { color }
        } else {
            background(color)
        }
    }
}
