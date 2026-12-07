package shop.autohitech.astatvpn

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.net.VpnService
import android.os.SystemClock
import android.view.View
import android.widget.RemoteViews
import androidx.core.content.ContextCompat
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.security.SecureRandom

/**
 * Виджеты на рабочем столе: маленький (2×2), средний (4×2) и большой (4×4). Показывают состояние VPN,
 * сервер и время подключения, кнопка подключает и отключает. В большом — вращающийся глобус и список
 * серверов: нажатие на сервер подключает к нему сразу, по готовой конфигурации, которую заранее передало
 * приложение (канал astat/widget в MainActivity). Без разрешения на VPN нажатие открывает приложение
 * (ссылка astatvpn://widget, её выполняет lib/core/widget_bridge.dart).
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
        if (intent.action == ACTION_SERVER) {
            install(context)
            connectTo(context, intent.getStringExtra(EXTRA_ID).orEmpty())
            return
        }
        super.onReceive(context, intent)
    }

    companion object {
        const val ACTION_TOGGLE = "shop.autohitech.astatvpn.WIDGET_TOGGLE"
        const val ACTION_SERVER = "shop.autohitech.astatvpn.WIDGET_SERVER"
        private const val EXTRA_ID = "id"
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

            // у «Авто» — с выбранной страной, как в уведомлении
            val name = (if (state == "disconnected") saved?.name else VpnBus.name ?: saved?.name)
                ?: selectedName(context)
                ?: ""
            val picked = if (connected) VpnBus.auto?.let { saved?.autoNames?.get(it) } else null
            val serverColor = if (state == "disconnected") MUTED else 0xFFFFFFFF.toInt()
            when (layout) {
                R.layout.widget_small -> {
                    // к чему подключено: флаг и код страны, у «Авто» — и выбранная страна
                    val line = listOfNotNull(name.takeIf { it.isNotBlank() }?.let(::shortName), picked?.let(::shortName)).joinToString(" → ")
                    views.setTextViewText(R.id.server, line)
                    views.setTextColor(R.id.server, serverColor)
                    views.setViewVisibility(R.id.server, if (line.isEmpty()) View.GONE else View.VISIBLE)
                }
                R.layout.widget_large -> {
                    views.setTextViewText(R.id.server, name.ifBlank { "Сервер не выбран" })
                    views.setTextColor(R.id.server, serverColor)
                    views.setTextViewText(R.id.picked, "→ ${picked.orEmpty()}")
                    views.setViewVisibility(R.id.picked, if (picked != null) View.VISIBLE else View.GONE)
                    renderGlobe(context, views, connected)
                    renderServers(context, views)
                }
                else -> {
                    val server = when {
                        picked != null && name.isNotBlank() -> "$name → $picked"
                        picked != null -> picked
                        name.isNotBlank() -> name
                        else -> "Сервер не выбран"
                    }
                    views.setTextViewText(R.id.server, server)
                    views.setTextColor(R.id.server, serverColor)
                }
            }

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

        /** Сервер, выбранный в приложении (если из него ещё ни разу не подключались). */
        private fun selectedName(context: Context): String? =
            WidgetServers.load(context)?.let { list -> list.items.firstOrNull { it.id == list.selected }?.name }

        /** Кадры вращающегося глобуса. Листает их сам ViewFlipper, без перерисовки виджета. */
        private fun renderGlobe(context: Context, views: RemoteViews, connected: Boolean) {
            val frames = if (connected) globeOn else globeOff
            views.removeAllViews(R.id.globe)
            for (text in frames) {
                val frame = RemoteViews(context.packageName, R.layout.widget_globe_frame)
                frame.setTextViewText(R.id.frame, text)
                frame.setTextColor(R.id.frame, if (connected) GREEN else DIM)
                views.addView(R.id.globe, frame)
            }
        }

        /** Полный оборот за 48 кадров по 250 мс (12 секунд). */
        private const val GLOBE_FRAMES = 48
        private val globeOff by lazy { List(GLOBE_FRAMES) { WidgetGlobe.frame(it * 2 * Math.PI / GLOBE_FRAMES) } }
        private val globeOn by lazy {
            List(GLOBE_FRAMES) { WidgetGlobe.frame(it * 2 * Math.PI / GLOBE_FRAMES, pulse = (it % 8) / 8.0) }
        }

        private const val MAX_SERVERS = 10

        private fun renderServers(context: Context, views: RemoteViews) {
            val list = WidgetServers.load(context)
            views.removeAllViews(R.id.servers_left)
            views.removeAllViews(R.id.servers_right)
            val items = list?.items.orEmpty().take(MAX_SERVERS)
            views.setViewVisibility(R.id.servers, if (items.isEmpty()) View.GONE else View.VISIBLE)
            views.setViewVisibility(R.id.servers_empty, if (items.isEmpty()) View.VISIBLE else View.GONE)
            val half = (items.size + 1) / 2
            val canConnect = vpnAllowed(context)
            for ((i, item) in items.withIndex()) {
                val selected = item.id == list?.selected
                val row = RemoteViews(context.packageName, R.layout.widget_server_row)
                row.setTextViewText(R.id.row_dot, if (selected) "●" else "○")
                row.setTextColor(R.id.row_dot, if (selected) GREEN else DIM)
                row.setTextViewText(R.id.row_name, shortName(item.name))
                row.setTextColor(R.id.row_name, if (selected) 0xFFFFFFFF.toInt() else MUTED)
                row.setTextViewText(R.id.row_ping, when { item.ping == null -> ""; item.ping < 0 -> "нет"; else -> item.ping.toString() })
                row.setOnClickPendingIntent(R.id.row, serverPending(context, i, item.id, list?.token.orEmpty(), canConnect))
                views.addView(if (i < half) R.id.servers_left else R.id.servers_right, row)
            }
        }

        private fun serverPending(context: Context, index: Int, id: String, token: String, direct: Boolean): PendingIntent {
            if (direct) {
                val intent = Intent(context, AstatWidgetLarge::class.java).setAction(ACTION_SERVER).putExtra(EXTRA_ID, id)
                return PendingIntent.getBroadcast(context, 100 + index, intent, PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
            }
            // без разрешения на VPN подключиться из фона нельзя: открываем приложение, оно спросит разрешение
            val uri = Uri.Builder().scheme("astatvpn").authority("widget")
                .appendQueryParameter("do", "server").appendQueryParameter("id", id).appendQueryParameter("t", token).build()
            val intent = Intent(Intent.ACTION_VIEW, uri, context, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            return PendingIntent.getActivity(context, 100 + index, intent, PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
        }

        private fun vpnAllowed(context: Context): Boolean = try { VpnService.prepare(context) == null } catch (_: Exception) { false }

        /** Подключение к серверу из списка: сохраняем его конфигурацию как последнее подключение и запускаем службу. */
        private fun connectTo(context: Context, id: String) {
            val entry = WidgetServers.config(context, id)
            if (entry == null || !vpnAllowed(context)) {
                refreshAll(context)
                return
            }
            Store.save(context, entry)
            WidgetServers.select(context, id)
            refreshAll(context)
            try {
                // служба сама переподключается, если туннель уже работает
                ContextCompat.startForegroundService(context, Intent(context, AstatVpnService::class.java).setAction(AstatVpnService.ACTION_START))
            } catch (_: Exception) {
                refreshAll(context)
            }
        }

        /**
         * Короткое имя сервера: флаг и код страны, протокол — сокращением.
         * «🇳🇱 Netherlands · Hysteria2» → «🇳🇱 NL·HY2», «🇪🇺 Авто» → «🇪🇺 АВТО». Так же на iOS (ShortServer).
         */
        fun shortName(name: String): String {
            val cps = name.codePoints().toArray()
            val regional = { cp: Int -> cp in 0x1F1E6..0x1F1FF }
            val i = cps.indices.firstOrNull { regional(cps[it]) && it + 1 < cps.size && regional(cps[it + 1]) }
            val flag = i?.let { String(cps, it, 2) }.orEmpty()
            val code = i?.let { "${(cps[it] - 0x1F1E6 + 'A'.code).toChar()}${(cps[it + 1] - 0x1F1E6 + 'A'.code).toChar()}" }.orEmpty()
            val lower = name.lowercase()
            val label = when {
                "авто" in lower || "auto" in lower -> "АВТО"
                code.isNotEmpty() -> buildString {
                    append(code)
                    if ("hysteria" in lower) append("·HY2")
                    if ("обход" in lower) append("·БС")
                }
                else -> name.trim().split(' ').first().take(8).uppercase()
            }
            return if (flag.isEmpty()) label else "$flag $label"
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

/** Список серверов для большого виджета и метка для ссылок astatvpn://widget. Пишет приложение. */
object WidgetServers {
    class Item(val id: String, val name: String, val ping: Int?)
    class List(val items: kotlin.collections.List<Item>, val selected: String?, val token: String)

    private fun file(context: Context) = File(context.noBackupFilesDir, "widget-servers.json")

    /** Метка для ссылок из виджета: приложение выполнит ссылку, только если она совпала. */
    fun token(context: Context): String {
        val prefs = context.getSharedPreferences("widget", Context.MODE_PRIVATE)
        prefs.getString("token", null)?.takeIf { it.length >= 32 }?.let { return it }
        val bytes = ByteArray(16).also { SecureRandom().nextBytes(it) }
        val value = bytes.joinToString("") { "%02x".format(it) }
        prefs.edit().putString("token", value).apply()
        return value
    }

    /** Сохраняет список; true — если он изменился. */
    fun save(context: Context, items: kotlin.collections.List<Map<*, *>>, selected: String?): Boolean {
        val json = JSONObject()
            .put("items", JSONArray(items.map { m ->
                JSONObject().put("id", m["id"]).put("name", m["name"]).apply { (m["ping"] as? Number)?.let { put("ping", it.toInt()) } }
            }))
            .put("selected", selected ?: JSONObject.NULL)
            .toString()
        val f = file(context)
        if (f.exists() && f.readText() == json) return false
        val tmp = File(context.noBackupFilesDir, "widget-servers.json.tmp")
        tmp.writeText(json)
        tmp.renameTo(f)
        return true
    }

    private fun configsFile(context: Context) = File(context.noBackupFilesDir, "widget-configs.json")

    /** Готовые конфигурации серверов (их строит приложение, как при обычном подключении). */
    fun saveConfigs(context: Context, items: kotlin.collections.List<Map<*, *>>, filter: String, apps: kotlin.collections.List<String>) {
        val json = JSONObject().put("filter", filter).put("apps", JSONArray(apps)).put("items", JSONArray(items.map { m ->
            JSONObject().put("id", m["id"]).put("name", m["name"]).put("config", m["config"])
                .put("autoNames", JSONObject((m["autoNames"] as? Map<*, *>)?.mapKeys { it.key.toString() } ?: emptyMap<String, Any>()))
        }))
        val tmp = File(context.noBackupFilesDir, "widget-configs.json.tmp")
        tmp.writeText(json.toString())
        tmp.renameTo(configsFile(context))
    }

    fun config(context: Context, id: String): Store.Saved? = try {
        val j = JSONObject(configsFile(context).readText())
        val arr = j.getJSONArray("items")
        val item = (0 until arr.length()).map { arr.getJSONObject(it) }.firstOrNull { it.optString("id") == id }
        item?.let {
            val names = it.optJSONObject("autoNames")
            val autoNames = names?.keys()?.asSequence()?.associateWith { k -> names.optString(k) }?.filterValues { v -> v.isNotEmpty() } ?: emptyMap()
            val apps = j.optJSONArray("apps") ?: JSONArray()
            Store.Saved(it.getString("config"), it.optString("name"), j.optString("filter", "off"), (0 until apps.length()).map { i -> apps.getString(i) }, autoNames)
        }
    } catch (_: Exception) { null }

    /** Отмечает сервер выбранным, не дожидаясь приложения (оно само подхватит выбор по имени сервера). */
    fun select(context: Context, id: String) {
        try {
            val f = file(context)
            val j = JSONObject(f.readText()).put("selected", id)
            val tmp = File(context.noBackupFilesDir, "widget-servers.json.tmp")
            tmp.writeText(j.toString())
            tmp.renameTo(f)
        } catch (_: Exception) {}
    }

    fun load(context: Context): List? = try {
        val j = JSONObject(file(context).readText())
        val arr = j.optJSONArray("items") ?: JSONArray()
        val items = (0 until arr.length()).map { arr.getJSONObject(it) }.map {
            Item(it.getString("id"), it.optString("name"), if (it.has("ping")) it.getInt("ping") else null)
        }
        List(items, j.optString("selected").ifEmpty { null }.takeIf { !j.isNull("selected") }, token(context))
    } catch (_: Exception) { null }
}

class AstatWidgetSmall : AstatWidget(R.layout.widget_small)
class AstatWidgetMedium : AstatWidget(R.layout.widget_medium)
class AstatWidgetLarge : AstatWidget(R.layout.widget_large)
