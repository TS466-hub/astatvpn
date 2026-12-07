import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/app_state.dart';
import '../core/error_text.dart';
import '../core/models.dart';
import '../core/subscription.dart';
import '../core/vpn.dart';
import 'ascii.dart';
import 'login.dart';
import 'server_row.dart';
import 'update_download.dart';
import 'theme.dart';
import 'widgets.dart';

enum _HomeMenu { servers, subscriptions }

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key, required this.app, this.wide = false, this.television = false});
  final AppState app;
  final bool wide;
  final bool television;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final _serverMenuKey = GlobalKey();
  final _subscriptionMenuKey = GlobalKey();
  final _subscriptionFocus = FocusNode(debugLabel: 'Выбор подписки');
  final _firstSubscriptionFocus = FocusNode(debugLabel: 'Первая подписка');
  final _pingFocus = FocusNode(debugLabel: 'Пинг серверов');
  final _firstServerFocus = FocusNode(debugLabel: 'Первый сервер');
  _HomeMenu? _menu;

  AppState get app => widget.app;

  @override
  void dispose() {
    _subscriptionFocus.dispose();
    _firstSubscriptionFocus.dispose();
    _pingFocus.dispose();
    _firstServerFocus.dispose();
    super.dispose();
  }

  void _toggleMenu(_HomeMenu menu) {
    setState(() => _menu = _menu == menu ? null : menu);
    if (widget.television && _menu == _HomeMenu.subscriptions && app.canSelectServer) {
      _firstSubscriptionFocus.requestFocus();
    }
    if (_menu != null) _revealMenu(menu);
  }

  KeyEventResult _onSubscriptionKey(FocusNode node, KeyEvent event) {
    final next = _menu == _HomeMenu.subscriptions ? _firstSubscriptionFocus : (_pingFocus.context != null && _pingFocus.canRequestFocus ? _pingFocus : _firstServerFocus);
    return _focusOnDown(event, next);
  }

  KeyEventResult _focusOnDown(KeyEvent event, FocusNode next) {
    if (!widget.wide || !app.canSelectServer || event is! KeyDownEvent || event.logicalKey != LogicalKeyboardKey.arrowDown) {
      return KeyEventResult.ignored;
    }
    if (next.context == null || !next.canRequestFocus) return KeyEventResult.ignored;
    FocusTraversalPolicy.defaultTraversalRequestFocusCallback(next);
    return KeyEventResult.handled;
  }

  void _revealMenu(_HomeMenu menu, {bool fromSubscription = false}) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _menu != menu) return;
      final key = menu == _HomeMenu.servers ? _serverMenuKey : _subscriptionMenuKey;
      final menuContext = key.currentContext;
      if (menuContext == null) return;
      Scrollable.ensureVisible(menuContext, alignmentPolicy: fromSubscription ? ScrollPositionAlignmentPolicy.explicit : ScrollPositionAlignmentPolicy.keepVisibleAtEnd);
    });
  }

  void _chooseProfile(Profile profile) {
    final openServers = !widget.wide && app.rememberedServer(profile) == null && profile.servers.isNotEmpty;
    app.selectProfile(profile);
    setState(() => _menu = openServers ? _HomeMenu.servers : null);
    if (widget.television) _subscriptionFocus.requestFocus();
    if (openServers) _revealMenu(_HomeMenu.servers, fromSubscription: true);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final state = app.status.state;
    final server = app.server;
    final profile = app.profile;
    final mode = switch (state) {
      VpnState.connected => GlobeMode.active,
      VpnState.connecting || VpnState.stopping => GlobeMode.working,
      VpnState.disconnected => app.busy ? GlobeMode.working : GlobeMode.idle,
    };
    final title = switch (state) {
      VpnState.connected => 'ПОДКЛЮЧЕНО',
      VpnState.connecting => 'ПОДКЛЮЧЕНИЕ',
      VpnState.stopping => 'ОТКЛЮЧЕНИЕ',
      VpnState.disconnected => 'НЕ ПОДКЛЮЧЕНО',
    };
    final platform = Theme.of(context).platform;
    final desktop = platform == TargetPlatform.macOS || platform == TargetPlatform.windows;
    final viewport = MediaQuery.sizeOf(context);
    final windowHeight = viewport.height;
    final tightColumns = widget.television || viewport.width < 960;
    final minWideGlobeHeight = (windowHeight * 0.375).clamp(96.0, 180.0);
    final globeHeight = widget.wide ? (windowHeight * (widget.television ? 0.42 : 0.34)).clamp(minWideGlobeHeight, 320.0) : (windowHeight * 0.36).clamp(180.0, 300.0);
    final connected = state == VpnState.connected;
    final accent = connected ? c.ok : c.text;
    final globe = AsciiGlobe(mode: mode, color: connected ? c.ok : null);

    final update = app.availableUpdate;
    final updateNotice = update == null
        ? null
        : RowsPanel(
            children: [
              SettingRow(
                title: 'Доступна версия ${update.version}',
                subtitle: app.downloadingUpdate ? 'Скачивание…' : 'Скачать обновление',
                onTap: app.downloadingUpdate ? null : () => startUpdateDownload(context, app, update),
              ),
            ],
          );

    final speeds = connected
        ? LayoutBuilder(
            builder: (context, constraints) {
              final available = app.status.trafficAvailable;
              final download = _Speed(label: 'ЗАГРУЗКА', value: available ? app.rxSpeed : null, total: app.status.rx, history: app.rxHistory);
              final upload = _Speed(label: 'ОТДАЧА', value: available ? app.txSpeed : null, total: app.status.tx, history: app.txHistory);
              final textScale = MediaQuery.textScalerOf(context).scale(14) / 14;
              if (constraints.maxWidth < 184 * textScale) {
                return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [download, const SizedBox(height: 8), upload]);
              }
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: download),
                  const SizedBox(width: 8),
                  Expanded(child: upload),
                ],
              );
            },
          )
        : null;

    // Глобус — главная кнопка. Подключение — удержанием (кольцо из # заполняется), чтобы не включить VPN случайно;
    // отключение и отмена — обычным нажатием. Отдельной кнопки «Отключить» нет (кроме телевизора).
    final canConnect = server != null && !app.needsService && !app.busy && state == VpnState.disconnected && app.canSelectServer;
    final VoidCallback? tapAction = switch (state) {
      _ when server == null || app.needsService || app.busy => null,
      VpnState.connecting => app.disconnect,
      VpnState.connected => app.canSelectServer ? app.toggle : null,
      _ => null,
    };
    final globeControl = ExcludeFocus(
      // на телевизоре для пульта есть отдельная кнопка
      excluding: widget.television,
      child: _HoldGlobe(
        globe: globe,
        state: state,
        working: app.busy || state == VpnState.connecting || state == VpnState.stopping,
        color: accent,
        onHold: canConnect ? app.toggle : null,
        onTap: tapAction,
      ),
    );

    final autoServer = app.autoServer;
    // для «Авто» показываем, какую страну оно выбрало сейчас
    final via = connected && autoServer != null ? '${server?.name ?? 'Авто'} → ${autoServer.name}' : null;

    final connection = <Widget>[
      desktop || widget.wide
          ? LayoutBuilder(
              builder: (context, constraints) {
                final size = globeHeight.clamp(0.0, constraints.maxWidth);
                return Center(
                  heightFactor: 1,
                  child: SizedBox.square(dimension: size, child: globeControl),
                );
              },
            )
          : SizedBox(height: 270, child: globeControl),
      const SizedBox(height: 6),
      Text(
        title,
        textAlign: TextAlign.center,
        style: mono(accent, 17, weight: FontWeight.w800, spacing: 2),
      ),
      if (connected) ...[
        const SizedBox(height: 6),
        _Timer(since: app.status.since),
        if (via != null)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(via, textAlign: TextAlign.center, maxLines: 1, overflow: TextOverflow.ellipsis, style: sans(c.muted, 13)),
          ),
      ] else if (server == null) ...[
        const SizedBox(height: 6),
        Text('добавьте подписку, чтобы начать', textAlign: TextAlign.center, style: sans(c.muted, 13)),
      ] else if (canConnect && !widget.television) ...[
        const SizedBox(height: 6),
        Text('удерживайте глобус, чтобы подключить', textAlign: TextAlign.center, style: sans(c.muted, 13)),
      ],
      const SizedBox(height: 14),
      if (!widget.wide && speeds != null) Padding(padding: const EdgeInsets.only(bottom: 8), child: speeds),
      if (app.lastError case final error?)
        Padding(
          padding: const EdgeInsets.only(bottom: 14),
          child: _ErrorPanel(
            key: ValueKey(error),
            error: describeError(error),
            onClose: app.clearError,
            onRetry: app.errorRetryable && state == VpnState.disconnected && server != null && !app.needsService
                ? () {
                    app.clearError();
                    app.connect();
                  }
                : null,
          ),
        ),
      if (app.needsService)
        Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: AstatButton('УСТАНОВИТЬ СЛУЖБУ', loading: app.busy, onTap: app.installService),
        ),
      if (app.needsReconnect) ...[
        if (app.status.serverName case final name?)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text('Сейчас: $name', textAlign: TextAlign.center, style: sans(c.muted, 13)),
          ),
        AstatButton('ПЕРЕПОДКЛЮЧИТЬ', loading: app.busy, onTap: app.reconnect),
        const SizedBox(height: 10),
      ],
      // На телевизоре глобус пультом не выбрать: там остаётся обычная кнопка.
      if (widget.television && server != null && state == VpnState.disconnected && !app.needsService) AstatButton('ПОДКЛЮЧИТЬ', loading: app.busy, onTap: app.toggle),
      if (widget.television && state != VpnState.disconnected)
        _QuietButton(label: state == VpnState.connecting ? 'ОТМЕНИТЬ' : 'ОТКЛЮЧИТЬ', autofocus: widget.television, onTap: state == VpnState.stopping || app.busy ? null : app.disconnect),
      if (widget.wide && speeds != null) ...[const SizedBox(height: 8), speeds],
    ];

    final subscription = <Widget>[
      if (profile != null) ...[
        SectionTitle(profile.kind == ProfileKind.local ? 'Подписки' : 'Подписка'),
        Focus(
          canRequestFocus: false,
          onKeyEvent: widget.television ? _onSubscriptionKey : null,
          child: _SubscriptionCard(profile: profile, focusNode: _subscriptionFocus, expanded: _menu == _HomeMenu.subscriptions, onTap: () => _toggleMenu(_HomeMenu.subscriptions)),
        ),
        if (_menu == _HomeMenu.subscriptions)
          _ChoiceList(
            key: _subscriptionMenuKey,
            children: [
              for (final (index, choice) in app.profiles.indexed)
                _ChoiceRow(
                  title: choice.name,
                  subtitle: plural(choice.servers.length, 'сервер', 'сервера', 'серверов'),
                  selected: profile.id == choice.id,
                  focusNode: widget.television && index == 0 ? _firstSubscriptionFocus : null,
                  onTap: !app.canSelectServer ? null : () => _chooseProfile(choice),
                ),
            ],
          ),
      ],
    ];

    if (!widget.wide) {
      return PageBody(children: [?updateNotice, ...connection, if (server == null) ..._onboarding(context), if (profile != null) ..._compactServers(profile, server), ...subscription]);
    }

    return PageBody(
      maxWidth: 1112,
      padding: EdgeInsets.all(tightColumns ? 16 : 28),
      children: [
        if (updateNotice != null) ...[updateNotice, const SizedBox(height: 16)],
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              flex: 3,
              child: Panel(
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: connection),
              ),
            ),
            SizedBox(width: tightColumns ? 16 : 24),
            Expanded(
              flex: 5,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (profile == null) const SectionTitle('Подписка'),
                  ...subscription,
                  if (profile != null) ...[
                    const SectionTitle('Серверы'),
                    if (profile.servers.isEmpty)
                      Panel(child: Text('Нет серверов', style: mono(c.muted, 13)))
                    else
                      _ChoiceList(
                        key: ValueKey(profile.id),
                        maxHeight: (windowHeight * 0.40).clamp(224.0, 480.0),
                        children: [
                          ?_pingRow(profile),
                          for (final (index, choice) in profile.servers.indexed)
                            ServerRow(
                              server: choice,
                              selected: server?.id == choice.id,
                              active: connected && !app.needsReconnect && server?.id == choice.id,
                              focusNode: widget.television && index == 0 ? _firstServerFocus : null,
                              subtitle: choice.auto ? _serverHint(choice) : null,
                              onTap: app.canSelectServer ? () => app.selectServer(profile, choice, reconnectImmediately: false) : null,
                            ),
                        ],
                      ),
                  ],
                  if (server == null) ...[if (profile != null) const SizedBox(height: 14), ..._onboarding(context)],
                ],
              ),
            ),
          ],
        ),
      ],
    );
  }

  List<Widget> _compactServers(Profile profile, ServerEntry? server) {
    final c = context.c;
    return [
      const SectionTitle('Сервер'),
      Panel(
        onTap: () => _toggleMenu(_HomeMenu.servers),
        child: Semantics(
          expanded: _menu == _HomeMenu.servers,
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      server?.name ?? 'Нет серверов',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: mono(c.text, 15, weight: FontWeight.w700),
                    ),
                    if (server != null) ...[const SizedBox(height: 4), Text(_serverHint(server), style: sans(c.muted, 13))],
                  ],
                ),
              ),
              if (server != null) ServerLatency(server: server),
              _MenuChevron(expanded: _menu == _HomeMenu.servers),
            ],
          ),
        ),
      ),
      if (_menu == _HomeMenu.servers && profile.servers.isNotEmpty)
        _ChoiceList(
          key: _serverMenuKey,
          children: [
            ?_pingRow(profile),
            for (final choice in profile.servers)
              _ChoiceRow(
                title: choice.name,
                subtitle: _serverHint(choice),
                selected: server?.id == choice.id,
                trailing: choice.auto || choice.delayMs != null ? ServerLatency(server: choice) : null,
                onTap: !app.canSelectServer
                    ? null
                    : () {
                        app.selectServer(profile, choice, reconnectImmediately: false);
                        setState(() => _menu = null);
                      },
              ),
          ],
        ),
    ];
  }

  /// Замер задержки — строка внутри списка серверов, а не отдельная кнопка в заголовке.
  Widget? _pingRow(Profile profile) {
    if (!profile.servers.any((server) => !server.auto)) return null;
    final c = context.c;
    final connected = app.status.state != VpnState.disconnected;
    final enabled = !app.busy && !app.pinging && !connected;
    return Semantics(
      button: true,
      enabled: enabled,
      child: InkWell(
        focusNode: _pingFocus,
        onTap: enabled ? () => app.pingProfile(profile) : null,
        canRequestFocus: enabled,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
          child: Row(
            children: [
              Expanded(
                child: Text.rich(
                  TextSpan(
                    children: [
                      TextSpan(
                        text: 'Проверить пинг',
                        style: sans(connected ? c.muted : c.text, 14, weight: FontWeight.w500),
                      ),
                      if (connected) TextSpan(text: '  при выключенном VPN', style: sans(c.muted, 12)),
                    ],
                  ),
                ),
              ),
              app.pinging
                  ? SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2, color: c.text))
                  : Text('↻', style: mono(connected ? c.muted : c.text, 15, weight: FontWeight.w700)),
            ],
          ),
        ),
      ),
    );
  }

  String _serverHint(ServerEntry server) {
    if (!server.auto) return server.protocol;
    final picked = server.id == app.server?.id ? app.autoServer : null;
    return picked != null ? 'сейчас ${picked.name}' : 'самый быстрый сервер выбирается сам';
  }

  List<Widget> _onboarding(BuildContext context) => [
    AstatButton('ВОЙТИ В АККАУНТ ASTAT', onTap: () => openLogin(context, app)),
    const SizedBox(height: 10),
    AstatButton('ДОБАВИТЬ ПОДПИСКУ ПО ССЫЛКЕ', ghost: true, onTap: () => showAddDialog(context, app)),
    const SizedBox(height: 14),
    Text(
      'Войдите в аккаунт, и подписка появится сама. Подойдёт и ссылка любого другого сервиса: VLESS, Hysteria2, Trojan, Shadowsocks, VMess.',
      textAlign: TextAlign.center,
      style: sans(context.c.muted, 13, height: 1.45),
    ),
  ];
}

class _Timer extends StatefulWidget {
  const _Timer({required this.since});
  final DateTime? since;

  @override
  State<_Timer> createState() => _TimerState();
}

class _TimerState extends State<_Timer> {
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) => setState(() {}));
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final since = widget.since;
    final d = since == null ? Duration.zero : DateTime.now().difference(since);
    final text = formatDuration(d.isNegative ? Duration.zero : d);
    return Semantics(
      label: 'Подключено $text',
      excludeSemantics: true,
      child: Text.rich(
        TextSpan(
          children: [
            TextSpan(text: 'в сети ', style: sans(c.muted, 13)),
            TextSpan(
              text: text,
              style: mono(c.text, 15, weight: FontWeight.w600, spacing: 1),
            ),
          ],
        ),
        textAlign: TextAlign.center,
      ),
    );
  }
}

/// Глобус с кольцом из символов. Пока глобус держат, кольцо заполняется знаками # и через [holdDuration]
/// вызывается [onHold] (подключение). Обычное нажатие вызывает [onTap] (отключение, отмена).
/// Во время подключения по кольцу бежит отрезок из #, после подключения кольцо целиком зелёное.
class _HoldGlobe extends StatefulWidget {
  const _HoldGlobe({required this.globe, required this.state, required this.working, required this.color, this.onHold, this.onTap});
  final Widget globe;
  final VpnState state;
  final bool working;
  final Color color;
  final VoidCallback? onHold;
  final VoidCallback? onTap;

  static const holdDuration = Duration(milliseconds: 1200);

  /// С какой доли заполнения кольцо дозаполняется само, если палец отпустили.
  static const finishFrom = 0.75;

  @override
  State<_HoldGlobe> createState() => _HoldGlobeState();
}

class _HoldGlobeState extends State<_HoldGlobe> with TickerProviderStateMixin {
  late final _hold = AnimationController(vsync: this, duration: _HoldGlobe.holdDuration)..addStatusListener(_holdStatus);
  late final _spin = AnimationController(vsync: this, duration: const Duration(milliseconds: 1400));
  DateTime? _pointerAt;
  // удержание сработало: отпускание пальца после него не должно считаться нажатием (оно бы отменило подключение)
  bool _holdFired = false;

  @override
  void initState() {
    super.initState();
    _syncSpin();
  }

  @override
  void didUpdateWidget(_HoldGlobe old) {
    super.didUpdateWidget(old);
    _syncSpin();
    if (widget.onHold == null && _hold.value > 0 && !_hold.isAnimating) _hold.value = 0;
    if (widget.state != VpnState.disconnected) _hold.value = 0;
  }

  void _syncSpin() {
    if (widget.working && !_spin.isAnimating) _spin.repeat();
    if (!widget.working && _spin.isAnimating) _spin.stop();
  }

  void _holdStatus(AnimationStatus status) {
    if (status != AnimationStatus.completed) return;
    final action = widget.onHold;
    if (action == null) return;
    _holdFired = true;
    HapticFeedback.mediumImpact();
    action();
  }

  void _down() {
    _pointerAt = DateTime.now();
    _holdFired = false;
    if (widget.onHold == null) return;
    HapticFeedback.selectionClick();
    _hold.forward();
  }

  void _up() {
    if (_hold.isCompleted) return;
    // кольцо почти заполнено: дозаполняем само и подключаем, как будто дождались
    if (_hold.value >= _HoldGlobe.finishFrom && widget.onHold != null) {
      _hold.animateTo(1, duration: const Duration(milliseconds: 150));
      return;
    }
    // отпустили раньше: кольцо быстро сматывается обратно
    _hold.animateBack(0, duration: const Duration(milliseconds: 250));
  }

  // Нажатие с клавиатуры или через экранный диктор (без пальца и мыши) подключает сразу: удерживать там нечем.
  void _activate() {
    if (_holdFired) {
      _holdFired = false;
      return;
    }
    final pointer = _pointerAt != null && DateTime.now().difference(_pointerAt!) < const Duration(seconds: 3);
    if (widget.onTap != null) {
      widget.onTap!();
    } else if (!pointer) {
      widget.onHold?.call();
    }
  }

  @override
  void dispose() {
    _hold.dispose();
    _spin.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final enabled = widget.onHold != null || widget.onTap != null;
    // кольцо и область нажатия — квадрат по центру, даже если места больше по ширине
    return LayoutBuilder(
      builder: (context, outer) => Center(
        child: SizedBox.square(
          dimension: outer.biggest.shortestSide,
          child: Semantics(
            button: true,
            enabled: enabled,
            label: switch (widget.state) {
              VpnState.disconnected => 'Подключить',
              VpnState.connecting => 'Отменить подключение',
              _ => 'Отключить',
            },
            onTap: enabled ? () => (widget.onTap ?? widget.onHold)!() : null,
            excludeSemantics: true,
            child: Listener(
              onPointerDown: enabled ? (_) => _down() : null,
              onPointerUp: (_) => _up(),
              onPointerCancel: (_) => _up(),
              child: Material(
                type: MaterialType.transparency,
                child: InkWell(
                  onTap: enabled ? _activate : null,
                  canRequestFocus: enabled,
                  customBorder: const CircleBorder(),
                  hoverColor: Colors.transparent,
                  splashColor: Colors.transparent,
                  highlightColor: Colors.transparent,
                  child: LayoutBuilder(
                    builder: (context, box) {
                      final size = box.biggest.shortestSide;
                      return Stack(
                        alignment: Alignment.center,
                        children: [
                          Padding(padding: EdgeInsets.all(size * 0.07), child: widget.globe),
                          Positioned.fill(
                            child: IgnorePointer(
                              child: AnimatedBuilder(
                                animation: Listenable.merge([_hold, _spin]),
                                builder: (context, _) => _HashRing(
                                  size: size,
                                  color: widget.color,
                                  dim: context.c.muted,
                                  full: widget.state == VpnState.connected && !widget.working,
                                  fill: _hold.value,
                                  spin: widget.working ? _spin.value : null,
                                ),
                              ),
                            ),
                          ),
                        ],
                      );
                    },
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Кольцо из символов: · — пусто, # — заполнено.
class _HashRing extends StatelessWidget {
  const _HashRing({required this.size, required this.color, required this.dim, required this.full, required this.fill, this.spin});
  final double size;
  final Color color;
  final Color dim;
  final bool full;
  final double fill;
  final double? spin;

  @override
  Widget build(BuildContext context) {
    final count = (size / 7).clamp(24, 44).round();
    final font = (size * 0.05).clamp(8.0, 14.0);
    final radius = size / 2 - font * 0.8;
    final center = size / 2;
    final items = <Widget>[];
    for (var i = 0; i < count; i++) {
      final t = i / count;
      bool lit;
      if (spin != null) {
        final d = (t - spin! + 1) % 1;
        lit = d < 0.22;
      } else {
        lit = full || t < fill;
      }
      final a = t * math.pi * 2;
      items.add(
        Positioned(
          left: center + math.sin(a) * radius - font * 0.32,
          top: center - math.cos(a) * radius - font * 0.62,
          child: Text(lit ? '#' : '·', style: mono(lit ? color : dim.withValues(alpha: 0.45), font, weight: FontWeight.w700, height: 1)),
        ),
      );
    }
    return SizedBox.square(
      dimension: size,
      child: Stack(clipBehavior: Clip.none, children: items),
    );
  }
}

/// Неброская кнопка без рамки: отключение не должно спорить с глобусом.
class _QuietButton extends StatelessWidget {
  const _QuietButton({required this.label, required this.onTap, this.autofocus = false});
  final String label;
  final VoidCallback? onTap;
  final bool autofocus;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    return Center(
      child: Semantics(
        button: true,
        enabled: onTap != null,
        label: label,
        excludeSemantics: true,
        child: InkWell(
          onTap: onTap,
          autofocus: autofocus,
          canRequestFocus: onTap != null,
          borderRadius: BorderRadius.circular(radius),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
            child: Text(label, style: mono(onTap == null ? c.muted.withValues(alpha: 0.5) : c.muted, 13, weight: FontWeight.w600, spacing: 1.2)),
          ),
        ),
      ),
    );
  }
}

/// Ошибка понятным языком: «Повторить», а исходный текст под «Подробнее».
class _ErrorPanel extends StatefulWidget {
  const _ErrorPanel({super.key, required this.error, required this.onClose, this.onRetry});
  final ErrorText error;
  final VoidCallback onClose;
  final VoidCallback? onRetry;

  @override
  State<_ErrorPanel> createState() => _ErrorPanelState();
}

class _ErrorPanelState extends State<_ErrorPanel> {
  bool _details = false;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final details = widget.error.details;
    return Panel(
      padding: const EdgeInsets.fromLTRB(14, 12, 6, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 1),
                child: Text('!', style: mono(c.text, 15, weight: FontWeight.w800)),
              ),
              const SizedBox(width: 10),
              Expanded(child: Text(widget.error.message, style: sans(c.text, 14, height: 1.4))),
              Semantics(
                button: true,
                label: 'Скрыть',
                excludeSemantics: true,
                child: InkWell(
                  onTap: widget.onClose,
                  borderRadius: BorderRadius.circular(radius),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                    child: Text('×', style: mono(c.muted, 16, weight: FontWeight.w700)),
                  ),
                ),
              ),
            ],
          ),
          if (widget.onRetry != null || details != null) ...[
            const SizedBox(height: 10),
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: Row(
                children: [
                  if (widget.onRetry != null) AstatButton('ПОВТОРИТЬ', small: true, onTap: widget.onRetry),
                  const Spacer(),
                  if (details != null)
                    InkWell(
                      onTap: () => setState(() => _details = !_details),
                      borderRadius: BorderRadius.circular(radius),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
                        child: Text(_details ? 'Скрыть подробности' : 'Подробнее', style: sans(c.muted, 13, weight: FontWeight.w500)),
                      ),
                    ),
                ],
              ),
            ),
          ],
          if (_details && details != null)
            Padding(
              padding: const EdgeInsets.only(top: 8, right: 8),
              child: SelectableText(details, style: mono(c.muted, 11, height: 1.45)),
            ),
        ],
      ),
    );
  }
}

class _Speed extends StatelessWidget {
  const _Speed({required this.label, required this.value, required this.total, required this.history});
  final String label;
  final int? value;
  final int total;
  final List<int> history;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final speed = value;
    return Panel(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: mono(c.muted, 10, weight: FontWeight.w700, spacing: 0.6)),
          const SizedBox(height: 2),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(speed == null ? '—' : '${formatBytes(speed)}/с', maxLines: 1, style: mono(c.text, 15, weight: FontWeight.w700)),
          ),
          if (speed != null) _Sparkline(history: history, color: c.ok),
          const SizedBox(height: 2),
          Text(speed == null ? 'нет данных' : 'за сессию ${formatBytes(total)}', style: sans(c.muted, 12)),
        ],
      ),
    );
  }
}

/// Маленький график скорости из блочных символов, в духе ASCII-глобуса.
class _Sparkline extends StatelessWidget {
  const _Sparkline({required this.history, required this.color});
  final List<int> history;
  final Color color;
  static const _bars = '▁▂▃▄▅▆▇█';

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      const size = 11.0;
      final count = (constraints.maxWidth / (size * 0.6)).floor().clamp(1, AppState.speedHistoryLength);
      final recent = history.length > count ? history.sublist(history.length - count) : history;
      final peak = recent.fold<int>(16 * 1024, (m, v) => v > m ? v : m);
      final line = recent.map((v) => _bars[((v / peak) * (_bars.length - 1)).round().clamp(0, _bars.length - 1)]).join();
      return ExcludeSemantics(
        child: Text(line.padLeft(count, '▁'), maxLines: 1, overflow: TextOverflow.clip, softWrap: false, style: mono(color.withValues(alpha: 0.8), size, height: 1.2)),
      );
    },
  );
}

class _SubscriptionCard extends StatelessWidget {
  const _SubscriptionCard({required this.profile, required this.focusNode, required this.expanded, required this.onTap});
  final Profile profile;
  final FocusNode focusNode;
  final bool expanded;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final lines = <String>[];
    final exp = profile.expireAt;
    if (exp != null) {
      final days = exp.difference(DateTime.now()).inHours / 24;
      lines.add(switch (days) {
        <= 0 => 'срок истёк',
        > lifetimeDays => 'бессрочно',
        _ => 'осталось ${plural(days.ceil(), 'день', 'дня', 'дней')}',
      });
    }
    if (profile.usedBytes != null) {
      final total = profile.totalBytes ?? 0;
      lines.add(total > 0 ? 'использовано ${formatBytes(profile.usedBytes!)} из ${formatBytes(total)}' : 'использовано ${formatBytes(profile.usedBytes!)}, без лимита');
    }
    if (lines.isEmpty && profile.updatedAt != null) lines.add('серверов: ${profile.servers.length}');
    return Panel(
      onTap: onTap,
      focusNode: focusNode,
      child: Semantics(
        expanded: expanded,
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    profile.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: mono(c.text, 15, weight: FontWeight.w700),
                  ),
                  if (lines.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(lines.join(' · '), style: sans(c.muted, 13)),
                    ),
                  if (profile.announce != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Text(profile.announce!, style: sans(c.text, 13, height: 1.4)),
                    ),
                  if (profile.lastError != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Text('Не удалось обновить: ${profile.lastError}', style: sans(c.text, 13, height: 1.4)),
                    ),
                ],
              ),
            ),
            _MenuChevron(expanded: expanded),
          ],
        ),
      ),
    );
  }
}

class _MenuChevron extends StatelessWidget {
  const _MenuChevron({required this.expanded});
  final bool expanded;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(left: 10),
    child: Icon(expanded ? Icons.expand_less : Icons.expand_more, color: context.c.muted, size: 20),
  );
}

class _ChoiceList extends StatelessWidget {
  const _ChoiceList({super.key, required this.children, this.maxHeight = 272});
  final List<Widget> children;
  final double maxHeight;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 6),
    child: Panel(
      padding: EdgeInsets.zero,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxHeight),
        child: ListView.separated(
          primary: false,
          shrinkWrap: true,
          padding: EdgeInsets.zero,
          itemCount: children.length,
          itemBuilder: (_, index) => children[index],
          separatorBuilder: (_, _) => Divider(height: 1, color: context.c.border),
        ),
      ),
    ),
  );
}

class _ChoiceRow extends StatelessWidget {
  const _ChoiceRow({required this.title, required this.subtitle, required this.selected, required this.onTap, this.focusNode, this.trailing});
  final String title;
  final String subtitle;
  final bool selected;
  final VoidCallback? onTap;
  final FocusNode? focusNode;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final check = selected ? Icon(Icons.check, size: 16, color: context.c.text) : null;
    final detail = trailing;
    return Semantics(
      selected: selected,
      button: true,
      child: SettingRow(
        title: title,
        subtitle: subtitle,
        onTap: onTap,
        focusNode: focusNode,
        trailing: check != null && detail != null ? Row(mainAxisSize: MainAxisSize.min, children: [check, detail]) : detail ?? check,
      ),
    );
  }
}

/// Окно добавления подписки или сервера. Сразу подставляет ссылку из буфера обмена, если она там есть.
Future<void> showAddDialog(BuildContext context, AppState app, {String? link}) async {
  final controller = TextEditingController(text: link);
  // На iOS чтение буфера без действия человека вызывает системный запрос «разрешить вставку» и задерживает
  // окно: там ссылку вставляют обычной командой «Вставить» в поле.
  if (link == null && !Platform.isIOS) {
    try {
      final clip = (await Clipboard.getData(Clipboard.kTextPlain).timeout(const Duration(seconds: 1)))?.text?.trim() ?? '';
      final candidate = normalizeImport(clip);
      if (candidate.startsWith('http') || RegExp(r'^(vless|vmess|trojan|ss|hysteria2|hy2|socks)://').hasMatch(candidate)) controller.text = clip;
    } catch (_) {}
  }
  if (!context.mounted) return;
  await showDialog<void>(
    context: context,
    builder: (ctx) {
      var loading = false;
      String? error;
      return StatefulBuilder(
        builder: (ctx, setState) {
          Future<void> submit() async {
            setState(() {
              loading = true;
              error = null;
            });
            try {
              final message = await app.addFromText(controller.text);
              if (ctx.mounted) Navigator.of(ctx).pop();
              if (context.mounted) toast(context, message);
            } on SubscriptionException catch (e) {
              setState(() => error = e.message);
            } catch (_) {
              setState(() => error = 'Не удалось добавить');
            } finally {
              if (ctx.mounted) setState(() => loading = false);
            }
          }

          return AlertDialog(
            title: const Text('Добавить'),
            // с открытой клавиатурой на небольшом экране содержимое не помещается: пусть прокручивается, а не наезжает на кнопки
            scrollable: true,
            content: SizedBox(
              width: 420,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text('Ссылка на подписку или на отдельный сервер. Можно вставить несколько серверов, каждый с новой строки.'),
                  const SizedBox(height: 14),
                  TextField(
                    controller: controller,
                    minLines: 2,
                    maxLines: 5,
                    autofocus: true,
                    autocorrect: false,
                    enableSuggestions: false,
                    keyboardType: TextInputType.url,
                    style: mono(ctx.c.text, 13),
                    decoration: const InputDecoration(hintText: 'https://… или vless://…'),
                  ),
                  if (error != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 10),
                      child: Text(error!, style: mono(ctx.c.text, 12, height: 1.45)),
                    ),
                ],
              ),
            ),
            actionsPadding: const EdgeInsets.fromLTRB(20, 0, 20, 18),
            actions: [
              Row(
                children: [
                  Expanded(child: AstatButton('ОТМЕНА', ghost: true, small: true, onTap: loading ? null : () => Navigator.of(ctx).pop())),
                  const SizedBox(width: 10),
                  Expanded(
                    child: AstatButton('ДОБАВИТЬ', small: true, loading: loading, onTap: submit),
                  ),
                ],
              ),
            ],
          );
        },
      );
    },
  );
}
