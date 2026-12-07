import 'dart:async';
import 'dart:io';
import 'dart:ui' show Size;

import 'package:flutter/foundation.dart';
import 'package:tray_manager/tray_manager.dart';
import 'package:window_manager/window_manager.dart';

import '../core/app_state.dart';
import '../core/vpn.dart';

/// Значок в трее Windows и строке меню macOS: показывает состояние подключения и даёт подключиться,
/// отключиться, открыть окно и выйти. Закрытие окна прячет приложение в трей, а не завершает его.
class DesktopTray {
  DesktopTray(this.app);

  final AppState app;
  // ссылки держим, пока работает приложение: иначе сборщик мусора освободит значок и меню
  TrayIcon? _icon;
  Window? _window;
  MenuItem? _status;
  MenuItem? _toggle;
  String? _shownIcon;
  bool _quitting = false;

  static bool get supported => !kIsWeb && (Platform.isMacOS || Platform.isWindows);

  void start() {
    if (!supported) return;
    try {
      _window = WindowManager.instance.getCurrent();
      _window?.addListener((event) {
        // крестик и Cmd+W прячут окно, приложение остаётся в трее; «Выйти» в меню закрывает по-настоящему
        if (event is WindowCloseRequestedEvent && !_quitting) {
          event.request.cancel();
          _window?.hide();
        }
      });

      final icon = TrayIcon.create();
      final menu = Menu.create();
      if (icon == null || menu == null) return;
      _icon = icon;
      _status = _item(menu, '○ Не подключено')?..isEnabled = false;
      menu.addSeparator();
      _toggle = _item(menu, 'Подключить', () => unawaited(app.toggle()));
      _item(menu, 'Открыть AstatVPN', _show);
      menu.addSeparator();
      _item(menu, 'Выйти', _quit);
      icon.setContextMenu(menu);
      // macOS: меню по щелчку, как у других значков строки меню. Windows: левый щелчок открывает окно, правый — меню
      icon.setContextMenuTrigger(Platform.isMacOS ? ContextMenuTrigger.clicked : ContextMenuTrigger.rightClicked);
      // Обработчик щелчков nativeapi ставит только при первом подписчике: без него на macOS
      // значок не реагирует на щелчок и меню не открывается, поэтому подписываемся всегда.
      icon.addListener((event) {
        if (Platform.isWindows && event is TrayIconClickedEvent) _show();
      });
      app.addListener(_update);
      _update();
      icon.setVisible(true);
    } catch (e) {
      debugPrint('Трей: $e');
    }
  }

  MenuItem? _item(Menu menu, String label, [void Function()? onClick]) {
    final item = MenuItem.createWithLabelAndType(label, MenuItemType.normal);
    if (item == null) return null;
    if (onClick != null) {
      item.addListener((event) {
        if (event is MenuItemClickedEvent) onClick();
      });
    }
    menu.addItem(item);
    return item;
  }

  static String state(AppState app) {
    if (app.busy && app.status.state == VpnState.disconnected) return 'connecting';
    return switch (app.status.state) {
      VpnState.connected => 'on',
      VpnState.connecting || VpnState.stopping => 'connecting',
      VpnState.disconnected => 'off',
    };
  }

  /// Что подключено: у «Авто» — с выбранной страной.
  static String serverLabel(AppState app) {
    final name = app.status.serverName ?? app.server?.name ?? '';
    final picked = app.autoServer?.name;
    if (picked != null) return name.isEmpty ? picked : '$name → $picked';
    return name;
  }

  /// Строка состояния для меню и подсказки.
  static String statusLine(AppState app) {
    final server = serverLabel(app);
    return switch (state(app)) {
      'on' => server.isEmpty ? 'Подключено' : 'Подключено · $server',
      'connecting' => app.status.state == VpnState.stopping ? 'Отключение…' : 'Подключение…',
      _ => 'Не подключено',
    };
  }

  void _update() {
    final icon = _icon;
    if (icon == null) return;
    final current = state(app);
    final line = statusLine(app);
    try {
      if (current != _shownIcon) {
        _shownIcon = current;
        icon.icon = ImageAsset.fromAsset(Platform.isWindows ? 'assets/tray/$current.ico' : 'assets/tray/$current.png');
        if (Platform.isMacOS) icon.iconSize = const Size.square(18).toNative();
      }
      icon.setTooltip('AstatVPN · ${line[0].toLowerCase()}${line.substring(1)}');
      _status?.label = '${current == 'on' ? '●' : '○'} $line';
      _toggle?.label = current == 'off' ? 'Подключить' : 'Отключить';
      _toggle?.isEnabled = app.canSelectServer && (current != 'off' || app.server != null);
    } catch (e) {
      debugPrint('Трей: $e');
    }
  }

  void _show() {
    _window?.show();
    _window?.focus();
  }

  void _quit() {
    _quitting = true;
    app.removeListener(_update);
    _icon?.setVisible(false);
    final window = _window;
    if (window != null) {
      window.close();
    } else {
      exit(0);
    }
  }
}
