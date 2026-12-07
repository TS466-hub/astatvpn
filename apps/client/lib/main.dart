import 'dart:async';
import 'dart:io';

import 'package:app_links/app_links.dart';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:window_manager/window_manager.dart';

import 'core/app_state.dart';
import 'core/models.dart';
import 'core/subscription_link.dart';
import 'core/vpn_desktop.dart';
import 'core/widget_bridge.dart';
import 'ui/desktop_tray.dart';
import 'ui/home.dart';
import 'ui/servers.dart';
import 'ui/settings.dart';
import 'ui/theme.dart';

const _tabLabels = ['ГЛАВНАЯ', 'СЕРВЕРЫ', 'НАСТРОЙКИ'];

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final television = Platform.isAndroid && await _isTelevision();
  if (television) {
    FocusManager.instance.highlightStrategy = FocusHighlightStrategy.alwaysTraditional;
  }
  // На Windows и macOS туннель поднимает системная служба, на телефонах — VPN-служба самой системы.
  final app = AppState(vpn: Platform.isWindows || Platform.isMacOS ? DesktopVpn() : null);
  final links = AppLinks().uriLinkStream;
  app.init();
  // значок состояния в трее (macOS и Windows); закрытие окна прячет приложение туда
  DesktopTray(app).start();
  // виджеты на рабочем столе macOS и iOS (на Android их обновляет служба VPN)
  final widgets = WidgetBridge(app)..start();
  runApp(AstatApp(app: app, links: links, widgets: widgets, television: television));
}

Future<bool> _isTelevision() async {
  const display = MethodChannel('astat/display');
  try {
    return await display.invokeMethod<bool>('isTelevision') ?? false;
  } on MissingPluginException {
    return false;
  } on PlatformException {
    return false;
  }
}

class AstatApp extends StatelessWidget {
  const AstatApp({super.key, required this.app, this.links, this.widgets, this.television = false});
  final AppState app;
  final Stream<Uri>? links;
  final WidgetBridge? widgets;
  final bool television;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: app,
        builder: (context, _) => MaterialApp(
          title: 'AstatVPN',
          debugShowCheckedModeBanner: false,
          theme: buildTheme(Brightness.light, television: television),
          darkTheme: buildTheme(Brightness.dark, television: television),
          themeMode: switch (app.settings.theme) {
            ThemeChoice.dark => ThemeMode.dark,
            ThemeChoice.light => ThemeMode.light,
            ThemeChoice.system => ThemeMode.system,
          },
          builder: television
              ? (context, child) {
                  final media = MediaQuery.of(context);
                  return MediaQuery(
                    data: media.copyWith(
                      navigationMode: NavigationMode.directional,
                      textScaler: media.textScaler.clamp(minScaleFactor: 1.2),
                    ),
                    child: Shortcuts(
                      shortcuts: const {
                        SingleActivator(LogicalKeyboardKey.arrowUp):
                            DirectionalFocusIntent(TraversalDirection.up, ignoreTextFields: false),
                        SingleActivator(LogicalKeyboardKey.arrowDown):
                            DirectionalFocusIntent(TraversalDirection.down, ignoreTextFields: false),
                      },
                      child: child!,
                    ),
                  );
                }
              : null,
          home: Shell(app: app, links: links, widgets: widgets, television: television),
        ),
      );
}

class Shell extends StatefulWidget {
  const Shell({super.key, required this.app, this.links, this.widgets, this.television = false});
  final AppState app;
  final Stream<Uri>? links;
  final WidgetBridge? widgets;
  final bool television;

  @override
  State<Shell> createState() => _ShellState();
}

class _ShellState extends State<Shell> with WidgetsBindingObserver {
  int _tab = 0;
  StreamSubscription<Uri>? _links;
  String? _pendingLink;
  bool _showingLink = false;

  void _showPendingLink() {
    if (!widget.app.ready || _pendingLink == null || _showingLink) return;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted || _showingLink || _pendingLink == null) return;
      final link = _pendingLink!;
      _pendingLink = null;
      _showingLink = true;
      try {
        await showAddDialog(context, widget.app, link: link);
      } finally {
        _showingLink = false;
        if (mounted && _pendingLink != null) setState(() {});
      }
    });
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _links = widget.links?.listen((uri) async {
      // ссылки из виджетов на рабочем столе (macOS и iOS)
      if (await widget.widgets?.handleLink(uri, showWindow: _showWindow) ?? false) return;
      final link = subscriptionFromAppLink(uri);
      if (link != null && mounted) setState(() => _pendingLink = link);
    }, onError: (Object _) {});
  }

  void _showWindow() {
    if (!Platform.isMacOS) return;
    try {
      final window = WindowManager.instance.getCurrent();
      window?.show();
      window?.focus();
    } catch (_) {}
  }

  @override
  void dispose() {
    _links?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // вернулись в приложение: подписка могла измениться (оплата, продление)
    if (state == AppLifecycleState.resumed && widget.app.ready) {
      unawaited(widget.app.checkForUpdatesOnOpen());
      widget.app.syncAccount();
      if (widget.app.settings.autoUpdate) widget.app.refreshDue();
    }
  }

  @override
  Widget build(BuildContext context) {
    _showPendingLink();
    final c = context.c;
    final app = widget.app;
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    final media = MediaQuery.of(context);
    final size = media.size;
    final television = widget.television;
    final desktop = theme.platform == TargetPlatform.macOS ||
        theme.platform == TargetPlatform.windows;
    final mobile = theme.platform == TargetPlatform.android || theme.platform == TargetPlatform.iOS;
    final tablet = mobile && size.shortestSide >= 600;
    final wide = television
        ? size.width >= 640
        : desktop
            ? size.width >= 800
            : mobile && (media.orientation == Orientation.landscape || (tablet && size.width >= 720));
    final pages = [
      HomeScreen(app: app, wide: wide, television: television),
      ServersScreen(app: app),
      SettingsScreen(app: app),
    ];
    void selectTab(int index) => setState(() => _tab = index);

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: (dark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark).copyWith(statusBarColor: Colors.transparent, systemNavigationBarColor: c.bg),
      child: Scaffold(
        body: SafeArea(
          bottom: wide,
          child: Column(children: [
            Container(
              decoration: wide
                  ? BoxDecoration(border: Border(bottom: BorderSide(color: c.border)))
                  : null,
              padding: wide
                  ? const EdgeInsets.symmetric(horizontal: 24, vertical: 16)
                  : const EdgeInsets.fromLTRB(18, 14, 18, 6),
              child: Row(children: [
                Text('ASTAT', style: mono(c.text, 16, weight: FontWeight.w800, spacing: 2)),
                Text(' VPN', style: mono(c.muted, 16, weight: FontWeight.w500, spacing: 2)),
                if (app.signedIn)
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.only(left: 12),
                      child: Text(
                        app.account?.name ?? '',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.end,
                        style: sans(c.muted, 13),
                      ),
                    ),
                  ),
              ]),
            ),
            Expanded(
              child: Row(children: [
                if (wide)
                  _SideNavigation(
                    index: _tab,
                    onTap: selectTab,
                    width: desktop ? (size.width < 960 ? 152 : 196) : (television ? 172 : 156),
                    autofocus: television,
                  ),
                Expanded(
                  key: const ValueKey('workspace'),
                  child: !app.ready
                      ? const SizedBox.shrink()
                      : IndexedStack(index: _tab, children: [
                          for (var i = 0; i < pages.length; i++)
                            ExcludeFocus(excluding: i != _tab, child: pages[i]),
                        ]),
                ),
              ]),
            ),
          ]),
        ),
        bottomNavigationBar: wide
            ? null
            : _TabBar(index: _tab, onTap: selectTab, autofocus: television),
      ),
    );
  }
}

class _SideNavigation extends StatelessWidget {
  const _SideNavigation({required this.index, required this.onTap, required this.width, required this.autofocus});
  final int index;
  final ValueChanged<int> onTap;
  final double width;
  final bool autofocus;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    const icons = [Icons.home_outlined, Icons.dns_outlined, Icons.settings_outlined];
    return Container(
      width: width,
      decoration: BoxDecoration(
        color: c.surface,
        border: Border(right: BorderSide(color: c.border)),
      ),
      child: ListView(
        primary: false,
        padding: const EdgeInsets.all(12),
        children: [
          for (var i = 0; i < _tabLabels.length; i++)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Semantics(
                selected: i == index,
                button: true,
                child: Material(
                  color: i == index ? c.surface2 : Colors.transparent,
                  borderRadius: BorderRadius.circular(radius),
                  child: InkWell(
                    autofocus: autofocus && i == index,
                    onTap: () => onTap(i),
                    borderRadius: BorderRadius.circular(radius),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
                      child: Row(children: [
                        Icon(icons[i], size: 18, color: i == index ? c.text : c.muted),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            _tabLabels[i],
                            style: mono(i == index ? c.text : c.muted, 12, weight: FontWeight.w700, spacing: 0.6),
                          ),
                        ),
                      ]),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _TabBar extends StatelessWidget {
  const _TabBar({required this.index, required this.onTap, required this.autofocus});
  final int index;
  final ValueChanged<int> onTap;
  final bool autofocus;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    return DecoratedBox(
      decoration: BoxDecoration(color: c.bg, border: Border(top: BorderSide(color: c.border))),
      child: SafeArea(
        top: false,
        child: Row(children: [
          for (var i = 0; i < _tabLabels.length; i++)
            Expanded(
              child: Semantics(
                selected: i == index,
                button: true,
                child: InkWell(
                  autofocus: autofocus && i == index,
                  onTap: () => onTap(i),
                  child: SizedBox(
                    height: 54,
                    // На узком экране или с крупным шрифтом системы «[ НАСТРОЙКИ ]» не помещается во вкладку:
                    // текст уменьшается, а не переносит «]» на вторую строку.
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      child: Center(
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                            i == index ? '[ ${_tabLabels[i]} ]' : _tabLabels[i],
                            maxLines: 1,
                            softWrap: false,
                            style: mono(i == index ? c.text : c.muted, 12, weight: i == index ? FontWeight.w800 : FontWeight.w500, spacing: 0.6),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ]),
      ),
    );
  }
}
