import SwiftUI
import WidgetKit

/// Расширение с виджетами для рабочего стола и Центра уведомлений macOS (macOS 14+).
@main
struct AstatMacWidgets: WidgetBundle {
    var body: some Widget {
        AstatHomeWidget()
    }
}
