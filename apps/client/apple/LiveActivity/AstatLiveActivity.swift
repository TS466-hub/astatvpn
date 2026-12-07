import ActivityKit
import SwiftUI
import WidgetKit

/// Расширение с Live Activity: экран блокировки, шторка уведомлений и Dynamic Island.
/// Стиль как в приложении: чёрный фон, моноширинный шрифт, зелёный акцент «подключено».
@main
struct AstatWidgets: WidgetBundle {
    var body: some Widget {
        AstatVpnLiveActivity()
    }
}

private enum Palette {
    static let ok = Color(red: 0x4A / 255, green: 0xDE / 255, blue: 0x80 / 255)
    static let text = Color.white
    static let muted = Color(white: 0.6)
    static let border = Color(white: 0.25)
}

private func mono(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
    .system(size: size, weight: weight, design: .monospaced)
}

/// Имя сервера набрано обычным шрифтом: в моноширинном флаги стран распадаются на две буквы-квадрата.
private func sans(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
    .system(size: size, weight: weight)
}

/// Имя сервера без эмодзи (флаги, ⚡): в Live Activity они не везде рисуются (в симуляторе — квадраты
/// с вопросом), а без них баннер ближе к чёрно-белому стилю приложения.
private func plain(_ name: String) -> String {
    let kept = name.unicodeScalars.filter { s in
        !(s.properties.isEmojiPresentation || (0x1F1E6...0x1F1FF).contains(s.value) || s.value == 0xFE0F || s.value == 0x200D)
    }
    let text = String(String.UnicodeScalarView(kept)).split(separator: " ").joined(separator: " ")
    return text.isEmpty ? "AstatVPN" : text
}

struct AstatVpnLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: AstatVpnAttributes.self) { context in
            LockScreenView(state: context.state)
                .activityBackgroundTint(.black)
                .activitySystemActionForegroundColor(Palette.ok)
        } dynamicIsland: { context in
            DynamicIsland {
                // всё в нижней области: в узких боковых секундомер переносился по цифрам
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("● ПОДКЛЮЧЕНО")
                                .font(mono(12, .bold))
                                .foregroundColor(Palette.ok)
                                .lineLimit(1)
                            Spacer(minLength: 8)
                            SessionTimer(since: context.state.since, size: 16)
                                .frame(width: 96, alignment: .trailing)
                        }
                        Text(plain(context.state.server))
                            .font(sans(15, .semibold))
                            .foregroundColor(Palette.text)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                        StopButton()
                    }
                    .padding(.horizontal, 6)
                }
            } compactLeading: {
                Text("●")
                    .font(mono(12, .bold))
                    .foregroundColor(Palette.ok)
            } compactTrailing: {
                SessionTimer(since: context.state.since, size: 12)
                    .frame(maxWidth: 64)
            } minimal: {
                Text("●")
                    .font(mono(12, .bold))
                    .foregroundColor(Palette.ok)
            }
            .keylineTint(Palette.ok)
        }
    }
}

/// Секундомер подключения: система сама обновляет его раз в секунду.
private struct SessionTimer: View {
    let since: Date
    let size: CGFloat
    var body: some View {
        Text(timerInterval: since...Date.distantFuture, countsDown: false)
            .font(mono(size, .semibold))
            .monospacedDigit()
            .foregroundColor(Palette.ok)
            .multilineTextAlignment(.trailing)
    }
}

private struct LockScreenView: View {
    let state: AstatVpnAttributes.ContentState
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("ASTAT VPN")
                    .font(mono(12, .bold))
                    .foregroundColor(Palette.muted)
                Spacer()
                Text("● ПОДКЛЮЧЕНО")
                    .font(mono(12, .bold))
                    .foregroundColor(Palette.ok)
            }
            Rectangle()
                .fill(Palette.border)
                .frame(height: 1)
            HStack(alignment: .firstTextBaseline) {
                Text(plain(state.server))
                    .font(sans(16, .semibold))
                    .foregroundColor(Palette.text)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Spacer(minLength: 8)
                SessionTimer(since: state.since, size: 17)
                    .frame(width: 104, alignment: .trailing)
            }
            StopButton()
        }
        .padding(14)
    }
}

/// «Отключить»: кнопка работает с iOS 17. На iOS 16 вместо неё подсказка открыть приложение.
private struct StopButton: View {
    var body: some View {
        if #available(iOS 17.0, *) {
            Button(intent: StopVpnIntent()) {
                Text("[ ОТКЛЮЧИТЬ ]")
                    .font(mono(13, .bold))
                    .foregroundColor(Palette.text)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(Palette.border, lineWidth: 1))
            }
            .buttonStyle(.plain)
        } else {
            Text("Отключить можно в приложении")
                .font(mono(11))
                .foregroundColor(Palette.muted)
        }
    }
}
