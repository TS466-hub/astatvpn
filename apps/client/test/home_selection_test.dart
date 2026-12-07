import 'package:astatvpn/core/app_state.dart';
import 'package:astatvpn/core/astat_api.dart';
import 'package:astatvpn/core/models.dart';
import 'package:astatvpn/core/subscription.dart';
import 'package:astatvpn/core/storage.dart';
import 'package:astatvpn/core/vpn.dart';
import 'package:astatvpn/main.dart';
import 'package:astatvpn/ui/ascii.dart';
import 'package:astatvpn/ui/home.dart';
import 'package:astatvpn/ui/widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

class _MemoryStorage extends Storage {
  @override
  Future<void> save(StoredState state) async {}
}

class _FakeVpn extends Vpn {
  late AppState app;
  final calls = <String>[];

  @override
  Future<bool> prepare() async => true;

  @override
  Future<void> start({required String config, required String name, required AppFilterMode filter, required List<String> apps, Map<String, String> autoNames = const {}}) async {
    calls.add('start:$name');
    app.status = VpnStatus(state: VpnState.connected, serverName: name);
  }

  @override
  Future<void> stop() async {
    calls.add('stop');
    app.status = const VpnStatus();
    // настоящая служба сообщает об отключении через поток состояний, а он обновляет экран
    // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
    app.notifyListeners();
  }

  @override
  Future<List<int>> ping(List<String> configs) async {
    calls.add('ping:${configs.length}');
    return List.generate(configs.length, (index) => 42 + index);
  }
}

ServerEntry _server(String name) =>
    parseSubscription('vless://123e4567-e89b-12d3-a456-426614174000@$name.example.com:443#$name').servers.single;

void main() {
  testWidgets('на iPad отсутствующий ответ счётчиков отличается от нулевого трафика', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1024, 768);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final app = AppState(storage: _MemoryStorage())
      ..ready = true
      ..status = VpnStatus.fromMap({'state': 'connected', 'trafficAvailable': false});
    addTearDown(app.dispose);

    await tester.pumpWidget(AstatApp(app: app));
    expect(find.text('нет данных').hitTestable(), findsNWidgets(2));

    app.status = VpnStatus.fromMap({'state': 'connected', 'trafficAvailable': true, 'rx': 42, 'tx': 23});
    await tester.pumpWidget(AstatApp(app: app));
    expect(find.text('нет данных'), findsNothing);
    expect(find.text('за сессию ${formatBytes(42)}').hitTestable(), findsOneWidget);
    expect(find.text('за сессию ${formatBytes(23)}').hitTestable(), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  }, variant: const TargetPlatformVariant({TargetPlatform.iOS}));

  testWidgets('главная адаптируется при изменении размера окна', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(380, 560);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);

    final name = List.filled(10, 'Длинное имя пользователя').join(' ');
    final vpn = _FakeVpn();
    final app = AppState(storage: _MemoryStorage(), vpn: vpn)
      ..ready = true
      ..token = 'test'
      ..account = AstatAccount(name: name, state: 'active')
      ..profiles.add(Profile(
        id: 'desktop',
        name: 'AstatVPN',
        kind: ProfileKind.url,
        servers: [_server('finland'), _server('sweden')],
      ));
    final backup = Profile(
      id: 'backup-desktop',
      name: 'Резервная подписка',
      kind: ProfileKind.url,
      servers: [_server('germany')],
    );
    app.profiles.add(backup);
    addTearDown(app.dispose);
    vpn.app = app;
    await app.connect();
    await tester.pumpWidget(AstatApp(app: app));
    final globe = find.byType(AsciiGlobe);
    final compactGlobe = tester.getSize(globe);
    expect(compactGlobe.width, compactGlobe.height);
    expect(find.text('[ ГЛАВНАЯ ]').hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
    final home = tester.state(find.byType(HomeScreen));

    tester.view.physicalSize = const Size(1280, 900);
    await tester.pump();
    final expandedGlobe = tester.getSize(globe);
    expect(expandedGlobe.height, greaterThan(compactGlobe.height));
    expect(expandedGlobe.width, expandedGlobe.height);
    final serversTab = find.byIcon(Icons.dns_outlined).hitTestable();
    final serverChoice = find.text('sweden').hitTestable();
    expect(tester.getCenter(serversTab).dx, lessThan(tester.getCenter(globe).dx));
    expect(tester.getCenter(serverChoice).dx, greaterThan(tester.getCenter(globe).dx));
    final download = tester.getCenter(find.text('ЗАГРУЗКА'));
    final upload = tester.getCenter(find.text('ОТДАЧА'));
    final disconnect = tester.getRect(find.text('ПОДКЛЮЧЕНО'));
    expect(download.dy, greaterThan(disconnect.bottom));
    expect(upload.dy, closeTo(download.dy, 1));
    expect(upload.dx, lessThan(tester.getCenter(serverChoice).dx));
    expect(tester.state(find.byType(HomeScreen)), same(home));

    // macOS opens at this size. A similarly sized Windows window uses the same layout.
    tester.view.physicalSize = const Size(800, 600);
    await tester.pump();
    expect(tester.getCenter(serversTab).dx, lessThan(tester.getCenter(globe).dx));
    expect(tester.getCenter(serverChoice).dx, greaterThan(tester.getCenter(globe).dx));
    final compactDownload = tester.getTopLeft(find.text('ЗАГРУЗКА'));
    final compactUpload = tester.getTopLeft(find.text('ОТДАЧА'));
    expect(compactDownload.dy, closeTo(compactUpload.dy, 1));
    expect(compactDownload.dx, lessThan(compactUpload.dx));
    expect(tester.takeException(), isNull);
    await tester.tap(serverChoice);
    await tester.pump();
    expect(app.server?.name, 'sweden');
    expect(app.needsReconnect, isTrue);
    expect(vpn.calls, ['start:finland']);

    await tester.tap(find.text('AstatVPN'));
    await tester.pump();
    await tester.tap(find.text('Резервная подписка'));
    await tester.pump();
    expect(app.profile, backup);
    expect(find.text('germany').hitTestable(), findsOneWidget);
    expect(find.text('sweden'), findsNothing);

    tester.view.physicalSize = const Size(960, 560);
    await tester.pump();
    expect(tester.getSize(globe).width, tester.getSize(globe).height);
    expect(find.text('germany').hitTestable(), findsOneWidget);

    tester.view.physicalSize = const Size(380, 560);
    await tester.pump();
    expect(find.text('[ ГЛАВНАЯ ]').hitTestable(), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('germany'),
      160,
      scrollable: find.descendant(of: find.byType(HomeScreen), matching: find.byType(Scrollable)),
    );
    await tester.pump();
    expect(find.text('germany').hitTestable(), findsOneWidget);
    expect(tester.state(find.byType(HomeScreen)), same(home));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  }, variant: const TargetPlatformVariant({TargetPlatform.macOS, TargetPlatform.windows}));

  testWidgets('планшет показывает две колонки в обеих ориентациях', (tester) async {
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final app = AppState(storage: _MemoryStorage())..ready = true;
    addTearDown(app.dispose);
    app.profiles.add(Profile(
      id: 'tablet',
      name: 'Подписка для планшета',
      kind: ProfileKind.url,
      servers: [_server('alpha'), _server('beta')],
    ));

    for (final size in [const Size(768, 1024), const Size(1024, 768)]) {
      tester.view.physicalSize = size;
      await tester.pumpWidget(AstatApp(app: app));
      final globe = find.byType(AsciiGlobe);
      final serversTab = find.byIcon(Icons.dns_outlined).hitTestable();
      final otherServer = find.text('beta').hitTestable();
      expect(tester.getCenter(serversTab).dx, lessThan(tester.getCenter(globe).dx));
      expect(tester.getCenter(otherServer).dx, greaterThan(tester.getCenter(globe).dx));
      expect(tester.takeException(), isNull);
    }
    await tester.tap(find.text('beta'));
    await tester.pump();
    expect(app.server?.name, 'beta');
    await tester.pumpWidget(const SizedBox.shrink());
  }, variant: const TargetPlatformVariant({TargetPlatform.android, TargetPlatform.iOS}));

  testWidgets('при повороте телефона раскладка меняется с сохранением вкладки и VPN', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);

    final vpn = _FakeVpn();
    final app = AppState(storage: _MemoryStorage(), vpn: vpn)..ready = true;
    addTearDown(app.dispose);
    vpn.app = app;
    app.profiles.add(Profile(
      id: 'phone',
      name: 'Подписка телефона',
      kind: ProfileKind.url,
      servers: [_server('alpha'), _server('beta')],
    ));
    await app.connect();
    await tester.pumpWidget(AstatApp(app: app));
    final globe = find.byType(AsciiGlobe);
    final home = tester.state(find.byType(HomeScreen));
    expect(find.text('[ ГЛАВНАЯ ]').hitTestable(), findsOneWidget);
    final download = find.text('ЗАГРУЗКА');
    final upload = find.text('ОТДАЧА');
    final downloadPanel = find.ancestor(of: download, matching: find.byType(Panel)).first;
    expect(tester.getSize(downloadPanel).height, lessThan(110));
    expect(tester.getCenter(upload).dy, closeTo(tester.getCenter(download).dy, 1));

    for (final size in [const Size(844, 390), const Size(568, 320)]) {
      tester.view.physicalSize = size;
      await tester.pump();
      final serversTab = find.byIcon(Icons.dns_outlined).hitTestable();
      final serverChoice = find.text('beta');
      expect(tester.getCenter(serversTab).dx, lessThan(tester.getCenter(globe).dx));
      expect(tester.getCenter(serverChoice).dx, greaterThan(tester.getCenter(globe).dx));
      expect(tester.getSize(globe).height, lessThan(180));
      final disconnect = tester.getRect(find.text('ПОДКЛЮЧЕНО'));
      expect(tester.getTopLeft(download).dy, greaterThan(disconnect.bottom));
      expect(tester.getCenter(upload).dx, lessThan(tester.getCenter(serverChoice).dx));
      if (size.width < 600) {
        expect(tester.getTopLeft(upload).dy, greaterThan(tester.getBottomLeft(download).dy));
      }
      await tester.ensureVisible(serverChoice);
      await tester.pump();
      expect(serverChoice.hitTestable(), findsOneWidget);
      expect(tester.state(find.byType(HomeScreen)), same(home));
      expect(tester.takeException(), isNull);
    }

    await tester.tap(find.byIcon(Icons.settings_outlined).hitTestable());
    await tester.pump();
    tester.view.physicalSize = const Size(390, 844);
    await tester.pump();
    expect(find.text('[ НАСТРОЙКИ ]').hitTestable(), findsOneWidget);
    expect(find.byIcon(Icons.dns_outlined).hitTestable(), findsNothing);
    expect(app.server?.name, 'alpha');
    expect(app.status.state, VpnState.connected);
    expect(vpn.calls, ['start:alpha']);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  }, variant: const TargetPlatformVariant({TargetPlatform.android, TargetPlatform.iOS}));

  testWidgets('глобус подключает и отключает', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final vpn = _FakeVpn();
    final app = AppState(storage: _MemoryStorage(), vpn: vpn)..ready = true;
    addTearDown(app.dispose);
    vpn.app = app;
    app.profiles.add(Profile(id: 'phone', name: 'Подписка', kind: ProfileKind.url, servers: [_server('alpha')]));
    await tester.pumpWidget(AstatApp(app: app));
    expect(find.text('удерживайте глобус, чтобы подключить'), findsOneWidget);
    // короткое нажатие не подключает
    await tester.tap(find.byType(AsciiGlobe));
    await tester.pump(const Duration(milliseconds: 400));
    expect(vpn.calls, isEmpty);
    // удержание чуть дольше полсекунды подключает, а отпускание пальца после этого не отменяет подключение
    final hold = await tester.startGesture(tester.getCenter(find.byType(AsciiGlobe)));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(vpn.calls, isEmpty);
    await tester.pump(const Duration(milliseconds: 350));
    await hold.up();
    await tester.pump();
    expect(vpn.calls, ['start:alpha']);
    expect(find.text('ПОДКЛЮЧЕНО'), findsOneWidget);
    // отключение — обычным нажатием
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(find.byType(AsciiGlobe));
    await tester.pump();
    expect(vpn.calls, ['start:alpha', 'stop']);
    // отпустили на 80%: кольцо дозаполняется само и подключает
    final early = await tester.startGesture(tester.getCenter(find.byType(AsciiGlobe)));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 480));
    await early.up();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(vpn.calls, ['start:alpha', 'stop', 'start:alpha']);
    // а на половине — нет
    await tester.tap(find.byType(AsciiGlobe));
    await tester.pump(const Duration(seconds: 1));
    expect(vpn.calls.last, 'stop');
    final half = await tester.startGesture(tester.getCenter(find.byType(AsciiGlobe)));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await half.up();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 800));
    expect(vpn.calls.where((c) => c.startsWith('start')).length, 2);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('пинг на главной показывает задержку выбранного сервера и других серверов подписки', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final vpn = _FakeVpn();
    final app = AppState(storage: _MemoryStorage(), vpn: vpn)..ready = true;
    addTearDown(app.dispose);
    final auto = ServerEntry(id: 'auto', name: 'Авто', protocol: 'Auto', address: '', port: 0, auto: true);
    final first = _server('alpha');
    final second = _server('beta');
    app.profiles.add(Profile(id: 'phone', name: 'Моя подписка', kind: ProfileKind.url, servers: [first, second, auto]));

    await tester.pumpWidget(AstatApp(app: app));
    // отдельной кнопки подключения и отключения нет: это делает глобус
    expect(find.text('ПОДКЛЮЧИТЬ'), findsNothing);
    expect(find.text('ОТКЛЮЧИТЬ'), findsNothing);
    // пинг — строка в списке серверов, а не кнопка в заголовке
    expect(find.text('ПИНГ'), findsNothing);
    await tester.tap(find.text('alpha').hitTestable());
    await tester.pump();
    final ping = find.text('Проверить пинг');
    await tester.ensureVisible(ping);
    await tester.pump();
    await tester.tap(ping.hitTestable());
    await tester.pump();
    expect(vpn.calls, ['ping:2']);
    expect(first.delayMs, 42);
    expect(second.delayMs, 43);
    expect(auto.delayMs, isNull);
    final selectedCard = find.ancestor(of: find.text('alpha').first, matching: find.byType(Panel)).first;
    final selectedLatency = find.descendant(of: selectedCard, matching: find.text('42 мс'));
    final selectedProtocol = find.descendant(of: selectedCard, matching: find.text(first.protocol));
    expect(tester.getTopLeft(selectedLatency).dx, greaterThan(tester.getTopRight(selectedProtocol).dx));

    final beta = find.text('beta');
    final betaRow = find.ancestor(of: beta, matching: find.byType(SettingRow));
    final betaProtocol = find.descendant(of: betaRow, matching: find.text(second.protocol));
    final betaLatency = find.descendant(of: betaRow, matching: find.text('43 мс'));
    expect(tester.getTopLeft(betaLatency).dx, greaterThan(tester.getTopRight(betaProtocol).dx));
    await tester.ensureVisible(beta);
    await tester.pump();
    await tester.tap(beta.hitTestable());
    await tester.pump();
    expect(app.server, second);
    expect(find.text('43 мс'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  }, variant: const TargetPlatformVariant({TargetPlatform.android, TargetPlatform.iOS}));

  testWidgets('телевизором можно управлять стрелками и кнопкой OK', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(960, 540);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final vpn = _FakeVpn();
    final app = AppState(storage: _MemoryStorage(), vpn: vpn)..ready = true;
    addTearDown(app.dispose);
    final first = Profile(id: 'tv', name: 'Домашняя подписка', kind: ProfileKind.url, servers: [_server('alpha'), _server('beta')]);
    final backup = Profile(
      id: 'tv-backup',
      name: 'Резервная подписка',
      kind: ProfileKind.url,
      servers: List.generate(8, (index) => _server('server-$index')),
    );
    app.profiles.addAll([first, backup]);
    await tester.pumpWidget(AstatApp(app: app, television: true));
    await tester.pump();

    Future<void> press(LogicalKeyboardKey key) async {
      await tester.sendKeyEvent(key);
      await tester.pump();
    }

    void expectFocus(String label) {
      final focus = FocusManager.instance.primaryFocus!.context!;
      final ink = focus.findAncestorWidgetOfExactType<InkWell>();
      expect(ink, isNotNull, reason: 'Ожидается фокус на «$label»');
      expect(
        find.descendant(of: find.byWidget(ink!), matching: find.text(label)),
        findsOneWidget,
        reason: 'Фокус: ${tester.widgetList<Text>(find.descendant(of: find.byWidget(ink), matching: find.byType(Text))).map((text) => text.data).join(', ')}',
      );
    }

    expectFocus('ГЛАВНАЯ');
    await press(LogicalKeyboardKey.arrowDown);
    expectFocus('СЕРВЕРЫ');
    await press(LogicalKeyboardKey.select);
    expect(find.text('+ ДОБАВИТЬ').hitTestable(), findsOneWidget);
    await press(LogicalKeyboardKey.arrowUp);
    await press(LogicalKeyboardKey.select);
    expect(find.text('beta').hitTestable(), findsOneWidget);
    await press(LogicalKeyboardKey.arrowRight);
    expectFocus('Домашняя подписка');
    await press(LogicalKeyboardKey.select);
    expect(find.text('Резервная подписка').hitTestable(), findsOneWidget);
    expectFocus('Домашняя подписка');
    await press(LogicalKeyboardKey.arrowDown);
    expectFocus('Резервная подписка');
    await press(LogicalKeyboardKey.select);
    expect(app.profile, backup);
    expectFocus('Резервная подписка');
    // пинг — первая строка списка серверов
    await press(LogicalKeyboardKey.arrowDown);
    expectFocus('Проверить пинг');
    await press(LogicalKeyboardKey.select);
    expect(vpn.calls, ['ping:8']);
    expect(backup.servers.first.delayMs, 42);
    expect(first.servers.every((server) => server.delayMs == null), isTrue);
    expect(find.text('42 мс').hitTestable(), findsOneWidget);
    await press(LogicalKeyboardKey.arrowDown);
    expectFocus('server-0');
    for (var index = 1; index < backup.servers.length; index++) {
      await press(LogicalKeyboardKey.arrowDown);
      expectFocus('server-$index');
    }
    expect(find.text('server-7').hitTestable(), findsOneWidget);
    await press(LogicalKeyboardKey.select);
    expect(app.server?.name, 'server-7');
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  }, variant: const TargetPlatformVariant({TargetPlatform.android}));

  testWidgets('ТВ занимает весь экран, стрелки выводят фокус из полей ввода', (tester) async {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (_) async => null);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(960, 540);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final app = AppState(storage: _MemoryStorage())..ready = true;
    addTearDown(app.dispose);
    await tester.pumpWidget(AstatApp(app: app, television: true));
    await tester.pump();

    final workspace = tester.getRect(find.byKey(const ValueKey('workspace')));
    expect(workspace.right, 960);
    expect(workspace.bottom, 540);
    final sideMenu = find.ancestor(of: find.text('ГЛАВНАЯ'), matching: find.byType(ListView));
    expect(tester.getTopLeft(sideMenu).dx, 0);

    Future<void> press(LogicalKeyboardKey key) async {
      await tester.sendKeyEvent(key);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
    }

    FocusNode fieldFocus(String label) => tester.widget<EditableText>(find.descendant(
      of: find.widgetWithText(TextField, label),
      matching: find.byType(EditableText),
    )).focusNode;

    await press(LogicalKeyboardKey.arrowRight);
    await press(LogicalKeyboardKey.select);
    expect(find.text('ВХОД'), findsOneWidget);
    final phone = fieldFocus('Номер телефона');
    final password = fieldFocus('Пароль');
    await press(LogicalKeyboardKey.arrowDown);
    expect(phone.hasPrimaryFocus, isTrue);
    await press(LogicalKeyboardKey.arrowDown);
    expect(password.hasPrimaryFocus, isTrue);
    await press(LogicalKeyboardKey.arrowDown);
    final focusedButton = FocusManager.instance.primaryFocus!.context!.findAncestorWidgetOfExactType<InkWell>();
    expect(focusedButton, isNotNull);
    expect(find.descendant(of: find.byWidget(focusedButton!), matching: find.text('ВОЙТИ')), findsOneWidget);
    await press(LogicalKeyboardKey.arrowUp);
    expect(password.hasPrimaryFocus, isTrue);

    await tester.pageBack();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await press(LogicalKeyboardKey.arrowDown);
    await press(LogicalKeyboardKey.select);
    expect(find.byType(AlertDialog), findsOneWidget);
    expect(tester.widget<EditableText>(find.byType(EditableText)).focusNode.hasPrimaryFocus, isTrue);
    await press(LogicalKeyboardKey.arrowDown);
    expect(tester.widget<EditableText>(find.byType(EditableText)).focusNode.hasPrimaryFocus, isFalse);
    await press(LogicalKeyboardKey.select);
    expect(find.byType(AlertDialog), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  }, variant: const TargetPlatformVariant({TargetPlatform.android}));

  test('выбор на главной сохраняет туннель до явного переподключения', () async {
    final vpn = _FakeVpn();
    final app = AppState(storage: _MemoryStorage(), vpn: vpn);
    addTearDown(app.dispose);
    vpn.app = app;

    final a = _server('alpha');
    final b = _server('beta');
    final c = _server('gamma');
    final first = Profile(id: 'first', name: 'First', kind: ProfileKind.url, servers: [a, b]);
    final second = Profile(id: 'second', name: 'Second', kind: ProfileKind.url, servers: [c]);
    app.profiles.addAll([first, second]);
    await app.connect();

    await app.selectServer(first, b, reconnectImmediately: false);
    expect(app.needsReconnect, isTrue);
    expect(vpn.calls, ['start:alpha']);

    app.selectProfile(second);
    expect(app.server?.id, c.id);
    app.selectProfile(first);
    expect(app.server?.id, b.id);
    expect(Profile.fromJson(first.toJson()).lastServerId, b.id);

    await app.reconnect();
    expect(vpn.calls, ['start:alpha', 'stop', 'start:beta']);
    expect(app.needsReconnect, isFalse);
  });

  testWidgets('меню на главной переключают подписку и её серверы', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 890);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);

    await tester.runAsync(() async {
      final font = FontLoader('JetBrainsMono');
      for (final weight in ['Regular', 'Medium', 'Bold', 'ExtraBold']) {
        font.addFont(rootBundle.load('assets/fonts/JetBrainsMono-$weight.ttf'));
      }
      await font.load();
    });

    final vpn = _FakeVpn();
    final app = AppState(storage: _MemoryStorage(), vpn: vpn)..ready = true;
    addTearDown(app.dispose);
    vpn.app = app;
    app.settings.theme = ThemeChoice.dark;
    final finland = _server('Finland')..delayMs = 104;
    final netherlands = _server('Netherlands')..delayMs = 87;
    final germany = _server('Germany')..delayMs = 96;
    final sweden = _server('Sweden')..delayMs = 115;
    final first = Profile(id: 'astat', name: 'AstatVPN', kind: ProfileKind.astat, servers: [finland, netherlands, germany]);
    final second = Profile(id: 'backup', name: 'Резервная подписка', kind: ProfileKind.url, servers: [sweden]);
    app.profiles.addAll([first, second]);
    await app.connect();
    await tester.pumpWidget(AstatApp(app: app));
    await tester.pump(const Duration(milliseconds: 200));

    await tester.tap(find.text('Finland'));
    await tester.pump();
    expect(find.text('Netherlands'), findsOneWidget);
    expect(find.text('Germany'), findsOneWidget);
    expect(find.text('Sweden'), findsNothing);
    expect(find.byIcon(Icons.check), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 200));

    await tester.tap(find.text('Netherlands'));
    await tester.pump();
    expect(vpn.calls, ['start:Finland']);
    expect(find.text('ПЕРЕПОДКЛЮЧИТЬ'), findsOneWidget);
    expect(find.text('Сейчас: Finland'), findsOneWidget);
    await tester.ensureVisible(find.text('ПЕРЕПОДКЛЮЧИТЬ'));
    await tester.pump();
    await tester.tap(find.text('ПЕРЕПОДКЛЮЧИТЬ'));
    await tester.pump();
    expect(vpn.calls, ['start:Finland', 'stop', 'start:Netherlands']);

    await tester.ensureVisible(find.text('AstatVPN'));
    await tester.tap(find.text('AstatVPN'));
    await tester.pump();
    expect(find.text('Резервная подписка'), findsOneWidget);
    expect(find.text('Germany'), findsNothing);
    expect(find.byIcon(Icons.check), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 200));

    await tester.tap(find.text('Резервная подписка'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(app.profile, second);
    expect(find.text('Sweden'), findsNWidgets(2));
    expect(find.text('Netherlands'), findsNothing);
    expect(vpn.calls, ['start:Finland', 'stop', 'start:Netherlands']);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
