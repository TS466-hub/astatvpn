import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'app_state.dart';
import 'models.dart';
import 'vpn.dart';

/// Виджеты на рабочем столе macOS, iOS и Android, канал astat/widget (apple/Runner/WidgetChannel.swift).
///
/// macOS: состояние VPN знает только приложение (с туннелем говорит оно, а не система), поэтому оно
/// передаёт его виджетам. Кнопка виджета — ссылка `astatvpn://widget?do=toggle&t=<метка>`.
/// iOS и Android: состояние пишут нативная часть и туннель (служба VPN), отсюда идёт только список серверов
/// (на Android канал в MainActivity.kt).
/// Везде строка сервера в большом виджете — ссылка `astatvpn://widget?do=server&id=<id>&t=<метка>`:
/// приложение открывается и подключается к этому серверу.
///
/// Приложение выполняет ссылку, только если метка совпала. Её знают приложение и виджет, поэтому
/// чужая страница не может переключить VPN ссылкой.
class WidgetBridge {
  WidgetBridge(this.app);

  final AppState app;
  static const _channel = MethodChannel('astat/widget');
  String? _token;
  String? _sent;
  String? _sentServers;
  bool _pendingToggle = false;
  String? _pendingServer;

  static bool get supported => !kIsWeb && (Platform.isMacOS || Platform.isIOS || Platform.isAndroid);

  void start() {
    if (!supported) return;
    app.addListener(_changed);
    unawaited(_loadToken());
    _changed();
  }

  Future<void> _loadToken() async {
    try {
      _token = await _channel.invokeMethod<String>('token');
    } catch (_) {}
  }

  void _changed() {
    if (Platform.isMacOS) _push();
    _pushServers();
    if (!app.ready || !app.canSelectServer) return;
    if (_pendingServer != null) {
      final id = _pendingServer!;
      _pendingServer = null;
      unawaited(_connectTo(id));
    } else if (_pendingToggle) {
      _pendingToggle = false;
      unawaited(app.toggle());
    }
  }

  void _pushServers() {
    final p = app.profile;
    final selected = app.server;
    final items = [
      for (final s in p?.servers ?? const <ServerEntry>[]) {'id': s.id, 'name': s.name, 'ping': s.delayMs},
    ];
    final args = <String, Object?>{'items': items, 'selected': selected?.id};
    final key = args.toString();
    if (key == _sentServers) return;
    _sentServers = key;
    _channel.invokeMethod<void>('servers', args).catchError((Object _) {});
  }

  /// Подключение к серверу, выбранному в большом виджете.
  Future<void> _connectTo(String id) async {
    final p = app.profile;
    final s = p?.servers.where((s) => s.id == id).firstOrNull;
    if (p == null || s == null) return;
    await app.selectServer(p, s);
    if (app.status.state == VpnState.disconnected) await app.connect();
  }

  void _push() {
    final status = app.status;
    final picked = app.autoServer?.name;
    final server = (status.state == VpnState.disconnected ? app.server?.name : (status.serverName ?? app.server?.name)) ?? '';
    final state = switch (status.state) {
      VpnState.connected => 'connected',
      VpnState.connecting => 'connecting',
      VpnState.stopping => 'stopping',
      VpnState.disconnected => app.busy ? 'connecting' : 'disconnected',
    };
    final args = <String, Object?>{
      'state': state,
      'server': server,
      'picked': picked,
      'since': state == 'connected' ? status.since?.millisecondsSinceEpoch : null,
      'ready': app.ready && app.server != null && !app.needsService,
    };
    final key = args.toString();
    if (key == _sent) return;
    _sent = key;
    _channel.invokeMethod<void>('update', args).catchError((Object _) {});
  }

  /// Ссылка из виджета. true — ссылка виджета (выполнена или отклонена), её не нужно разбирать дальше.
  Future<bool> handleLink(Uri link, {required void Function() showWindow}) async {
    if (link.scheme != 'astatvpn' || link.host != 'widget') return false;
    if (!supported) return true;
    final action = link.queryParameters['do'];
    if (action == 'toggle' || action == 'server') {
      if (_token == null) await _loadToken();
      final token = _token;
      if (token == null || token.length < 32 || link.queryParameters['t'] != token) {
        // метка не совпала (ссылка не из виджета): ничего не переключаем, просто показываем окно
        showWindow();
        return true;
      }
      if (action == 'server') {
        showWindow();
        final id = link.queryParameters['id'] ?? '';
        if (app.ready && app.canSelectServer) {
          await _connectTo(id);
        } else {
          _pendingServer = id;
        }
        return true;
      }
      if (app.ready && app.canSelectServer) {
        unawaited(app.toggle());
      } else {
        // приложение только что запущено ссылкой: переключим, когда оно прочитает состояние
        _pendingToggle = true;
      }
      return true;
    }
    showWindow();
    return true;
  }
}
