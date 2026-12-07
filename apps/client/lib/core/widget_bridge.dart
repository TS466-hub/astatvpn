import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'app_state.dart';
import 'vpn.dart';

/// Виджеты на рабочем столе macOS. Состояние VPN знает только приложение (с туннелем говорит оно,
/// а не система), поэтому оно передаёт его виджетам через канал astat/widget (apple/Runner/WidgetChannel.swift).
/// Кнопка виджета — ссылка `astatvpn://widget?do=toggle&t=<метка>`: приложение переключает VPN, только если
/// метка совпала. Её знают приложение и виджет, поэтому чужая страница не может отключить VPN ссылкой.
///
/// На Android виджеты обновляет сама служба VPN, на iOS — приложение и туннель без участия экрана.
class WidgetBridge {
  WidgetBridge(this.app);

  final AppState app;
  static const _channel = MethodChannel('astat/widget');
  String? _token;
  String? _sent;
  bool _pendingToggle = false;

  static bool get supported => !kIsWeb && Platform.isMacOS;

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
    _push();
    if (_pendingToggle && app.ready && app.canSelectServer) {
      _pendingToggle = false;
      unawaited(app.toggle());
    }
  }

  void _push() {
    final status = app.status;
    final picked = app.autoServer?.name;
    final name = status.state == VpnState.disconnected ? app.server?.name : (status.serverName ?? app.server?.name);
    final server = picked != null && (name ?? '').isNotEmpty ? '$name → $picked' : picked ?? name ?? '';
    final state = switch (status.state) {
      VpnState.connected => 'connected',
      VpnState.connecting => 'connecting',
      VpnState.stopping => 'stopping',
      VpnState.disconnected => app.busy ? 'connecting' : 'disconnected',
    };
    final args = <String, Object?>{
      'state': state,
      'server': server,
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
    if (action == 'toggle') {
      if (_token == null) await _loadToken();
      final token = _token;
      if (token == null || token.length < 32 || link.queryParameters['t'] != token) {
        // метка не совпала (ссылка не из виджета): ничего не переключаем, просто показываем окно
        showWindow();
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
