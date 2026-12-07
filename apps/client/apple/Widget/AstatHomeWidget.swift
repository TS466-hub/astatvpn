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
}

struct HomeProvider: TimelineProvider {
    func placeholder(in context: Context) -> HomeEntry {
        HomeEntry(date: Date(), state: .empty)
    }

    func getSnapshot(in context: Context, completion: @escaping (HomeEntry) -> Void) {
        // в галерее виджетов показываем пример подключённого состояния
        let sample = AstatWidgetState(state: "connected", server: "Нидерланды", since: Date().addingTimeInterval(-754).timeIntervalSince1970, ready: true, token: nil)
        completion(HomeEntry(date: Date(), state: context.isPreview ? sample : AstatWidgetState.load()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<HomeEntry>) -> Void) {
        let state = AstatWidgetState.load()
        // Обновляет виджеты тот, кто меняет состояние (приложение, туннель, кнопка). Промежуточное
        // состояние на всякий случай перепроверяем позже, чтобы «подключение…» не висело вечно.
        let busy = state?.state == "connecting" || state?.state == "stopping"
        let policy: TimelineReloadPolicy = busy ? .after(Date().addingTimeInterval(20)) : .never
        completion(Timeline(entries: [HomeEntry(date: Date(), state: state)], policy: policy))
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

/// Глобус из символов, как на главном экране приложения, повёрнутый к Европе.
private let globeArt = [
    "         ======+++==         ",
    "      -++**###*****++=-      ",
    "    -+*##%%%%%%%%%.#  =--    ",
    "   -*##%%@@@@@@@@@@@%   --   ",
    "  =*#%%@@@@@@@@@@@@@@@  .--  ",
    "  -**#%%@@@@@@@@@@@@@@@%  =  ",
    "  =*# %@@ @@@@@@@@@@@%%#  -  ",
    "  =** %%    @@@@@@@@@@%% ==  ",
    "  ==:   .   @@@@@@@@@   .=-  ",
    "   --       @ @@@@@@    ==   ",
    "    ---   . %%%%%%%#  ---    ",
    "      ----=     ###----      ",
    "         -----------         ",
].joined(separator: "\n")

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
        return state.server.isEmpty ? "Сервер не выбран" : state.server
    }

    var body: some View {
        content
            .legacyPadding(small ? 14 : 16)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .widgetBackground(Color.black)
            .environment(\.colorScheme, .dark)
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
                    .padding(.top, 10)
                if connected, let since = state?.since {
                    WidgetTimer(since: since, size: 18).padding(.top, 4)
                }
                Spacer(minLength: 6)
                ToggleButton(state: state, compact: true)
            }
        case .systemLarge:
            VStack(alignment: .leading, spacing: 0) {
                header
                Text(globeArt)
                    .font(mono(11, .bold))
                    .minimumScaleFactor(0.4)
                    .multilineTextAlignment(.center)
                    .foregroundColor(connected ? Palette.ok : Palette.dim)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                Rectangle().fill(Palette.border).frame(height: 1)
                serverRow.padding(.top, 10)
                ToggleButton(state: state, compact: false).padding(.top, 12)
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
