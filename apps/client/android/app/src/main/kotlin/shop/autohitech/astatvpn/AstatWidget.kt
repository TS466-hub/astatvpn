package shop.autohitech.astatvpn

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.net.VpnService
import android.os.SystemClock
import android.view.View
import android.widget.RemoteViews
import androidx.core.content.ContextCompat

/**
 * Виджеты на рабочем столе: маленький (2×2), средний (4×2) и большой (4×4). Показывают состояние VPN,
 * сервер и время подключения, кнопка подключает и отключает.
 *
 * Состояние берётся из VpnBus: служба VPN живёт в том же процессе, поэтому, пока туннель работает,
 * VpnBus знает правду. Если процесса нет, туннеля тоже нет, и «отключено» верно.
 * Перерисовка — только при смене состояния, сервера или страны «Авто», не каждую секунду:
 * секундомер система ведёт сама.
 */
abstract class AstatWidget(private val layout: Int) : AppWidgetProvider() {
    override fun onUpdate(context: Context, manager: AppWidgetManager, ids: IntArray) {
        install(context)
        manager.updateAppWidget(ids, render(context, layout))
    }

    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action == ACTION_TOGGLE) {
            install(context)
            toggle(context)
            return
        }
        super.onReceive(context, intent)
    }

    companion object {
        const val ACTION_TOGGLE = "shop.autohitech.astatvpn.WIDGET_TOGGLE"
        private const val GREEN = 0xFF4ADE80.toInt()
        private const val MUTED = 0xFF999999.toInt()
        private const val DIM = 0xFF555555.toInt()

        private val kinds = listOf(
            AstatWidgetSmall::class.java to R.layout.widget_small,
            AstatWidgetMedium::class.java to R.layout.widget_medium,
            AstatWidgetLarge::class.java to R.layout.widget_large,
        )

        @Volatile private var installed = false
        private var shown: String? = null

        /** Подписывает виджеты на изменения VpnBus. Один раз на процесс; вызывать можно сколько угодно. */
        fun install(context: Context) {
            if (installed) return
            synchronized(this) {
                if (installed) return
                installed = true
            }
            val app = context.applicationContext
            VpnBus.addListener { s ->
                val key = "${s["state"]}|${s["name"]}|${s["auto"]}|${s["since"]}"
                if (key != shown) {
                    shown = key
                    refreshAll(app)
                }
            }
        }

        fun refreshAll(context: Context) {
            val manager = AppWidgetManager.getInstance(context) ?: return
            for ((cls, layout) in kinds) {
                val ids = try { manager.getAppWidgetIds(ComponentName(context, cls)) } catch (_: Exception) { continue }
                if (ids.isNotEmpty()) manager.updateAppWidget(ids, render(context, layout))
            }
        }

        /** Подключиться из виджета можно, если разрешение на VPN уже дано и сервер выбран в приложении. */
        private fun ready(context: Context): Boolean =
            try { VpnService.prepare(context) == null && Store.load(context) != null } catch (_: Exception) { false }

        private fun render(context: Context, layout: Int): RemoteViews {
            val state = VpnBus.state
            val saved = Store.load(context)
            val connected = state == "connected"
            val views = RemoteViews(context.packageName, layout)
            val small = layout == R.layout.widget_small

            views.setTextViewText(R.id.status, when (state) {
                "connected" -> "● ПОДКЛЮЧЕНО"
                "connecting" -> "◌ ПОДКЛЮЧЕНИЕ…"
                "stopping" -> "◌ ОТКЛЮЧЕНИЕ…"
                else -> "○ ОТКЛЮЧЕНО"
            })
            views.setTextColor(R.id.status, if (connected) GREEN else MUTED)

            if (!small) {
                // у «Авто» — с выбранной страной, как в уведомлении
                val name = (if (state == "disconnected") saved?.name else VpnBus.name ?: saved?.name).orEmpty()
                val picked = if (connected) VpnBus.auto?.let { saved?.autoNames?.get(it) } else null
                val server = when {
                    picked != null && name.isNotBlank() -> "$name → $picked"
                    picked != null -> picked
                    name.isNotBlank() -> name
                    else -> "Сервер не выбран"
                }
                views.setTextViewText(R.id.server, server)
                views.setTextColor(R.id.server, if (state == "disconnected") MUTED else 0xFFFFFFFF.toInt())
            }
            if (layout == R.layout.widget_large) views.setTextColor(R.id.globe, if (connected) GREEN else DIM)

            val since = VpnBus.since
            if (connected && since > 0) {
                // секундомер считает от времени загрузки системы, а не от времени суток
                views.setChronometer(R.id.timer, SystemClock.elapsedRealtime() - (System.currentTimeMillis() - since), null, true)
                views.setViewVisibility(R.id.timer, View.VISIBLE)
            } else {
                views.setChronometer(R.id.timer, SystemClock.elapsedRealtime(), null, false)
                views.setViewVisibility(R.id.timer, View.GONE)
            }

            val ready = ready(context)
            views.setTextViewText(R.id.button, when {
                state == "connected" -> if (small) "[ ВЫКЛ ]" else "[ ОТКЛЮЧИТЬ ]"
                state == "connecting" -> if (small) "[ ОТМЕНА ]" else "[ ОТМЕНИТЬ ]"
                state == "stopping" -> "[ … ]"
                !ready -> if (small) "[ ОТКРЫТЬ ]" else "[ ОТКРЫТЬ ПРИЛОЖЕНИЕ ]"
                else -> if (small) "[ ВКЛ ]" else "[ ПОДКЛЮЧИТЬ ]"
            })
            views.setTextColor(R.id.button, if (connected) GREEN else 0xFFFFFFFF.toInt())
            views.setInt(R.id.button, "setBackgroundResource", if (connected) R.drawable.widget_button_on else R.drawable.widget_button)

            // Без разрешения на VPN или без сервера кнопка сразу открывает приложение: из фона
            // окно разрешения не показать, а запуск экрана из широковещательного приёмника Android ограничивает.
            val action = if (state == "disconnected" && !ready) openApp(context) else togglePending(context)
            views.setOnClickPendingIntent(R.id.button, action)
            views.setOnClickPendingIntent(R.id.root, if (small) action else openApp(context))
            return views
        }

        private fun togglePending(context: Context): PendingIntent = PendingIntent.getBroadcast(
            context, 10,
            Intent(context, AstatWidgetSmall::class.java).setAction(ACTION_TOGGLE),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )

        private fun openApp(context: Context): PendingIntent {
            val intent = context.packageManager.getLaunchIntentForPackage(context.packageName)
                ?: Intent(context, MainActivity::class.java)
            return PendingIntent.getActivity(context, 11, intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK), PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
        }

        /** То же, что плитка в быстрых настройках: подключение по последнему выбранному серверу. */
        private fun toggle(context: Context) {
            val intent = Intent(context, AstatVpnService::class.java)
            try {
                when (VpnBus.state) {
                    "connected", "connecting" -> context.startService(intent.setAction(AstatVpnService.ACTION_STOP))
                    "disconnected" -> if (ready(context)) {
                        ContextCompat.startForegroundService(context, intent.setAction(AstatVpnService.ACTION_START))
                    } else {
                        refreshAll(context)
                    }
                }
            } catch (_: Exception) {
                refreshAll(context)
            }
        }
    }
}

class AstatWidgetSmall : AstatWidget(R.layout.widget_small)
class AstatWidgetMedium : AstatWidget(R.layout.widget_medium)
class AstatWidgetLarge : AstatWidget(R.layout.widget_large)
