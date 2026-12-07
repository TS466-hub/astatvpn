import 'dart:async';
import 'dart:io';

import 'package:astatvpn/core/app_state.dart';
import 'package:astatvpn/core/client_updates.dart';
import 'package:astatvpn/core/storage.dart';
import 'package:astatvpn/core/vpn.dart';
import 'package:astatvpn/main.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class _StartupStorage extends Storage {
  @override
  Future<StoredState> load() async => StoredState();

  @override
  Future<String?> readToken() async => null;
}

class _StartupVpn extends Vpn {
  _StartupVpn(this.initial);
  final VpnState initial;

  @override
  Stream<VpnStatus> get statusStream => const Stream.empty();

  @override
  Future<VpnStatus> status() async => VpnStatus(state: initial);

  @override
  Future<Map<String, String>> deviceInfo() async => {};
}

void main() {
  const manifest = {
    'android': {'version': '0.1.3', 'build': 4, 'notes': 'Новые правила'},
    'windows': {'version': '0.1.0', 'build': 1},
  };

  test('обновление выбирается по платформе и номеру сборки', () {
    final update = parseClientUpdate(manifest, 'android', 2)!;
    expect(update.version, '0.1.3');
    expect(update.notes, 'Новые правила');
    expect(update.installer.path, '/client-releases/AstatVPN-android-4.apk');
    expect(parseClientUpdate(manifest, 'android', 4), isNull);
    expect(parseClientUpdate(manifest, 'windows', 2), isNull);
    expect(parseClientUpdate(manifest, 'ios', 1), isNull);
  });

  test('неверный номер сборки не предлагается для установки', () {
    expect(
      () => parseClientUpdate({'android': {'version': '0.1.3', 'build': '4'}}, 'android', 2),
      throwsFormatException,
    );
  });

  testWidgets('автопроверка при запуске и возвращении работает только при отключённом соединении', (tester) async {
    final requests = <Uri>[];
    final client = MockClient((request) async {
      requests.add(request.url);
      return http.Response('{}', 200);
    });
    final app = AppState(storage: _StartupStorage(), vpn: _StartupVpn(VpnState.disconnected), client: client);
    addTearDown(app.dispose);
    await app.init();
    await tester.pumpWidget(AstatApp(app: app));
    await tester.pump();
    expect(requests, hasLength(1));

    Future<void> reopen(VpnState state) async {
      app.status = VpnStatus(state: state);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
    }

    await reopen(VpnState.connected);
    await reopen(VpnState.connecting);
    await reopen(VpnState.stopping);
    expect(requests, hasLength(1));
    await reopen(VpnState.disconnected);
    await reopen(VpnState.disconnected);
    expect(requests, hasLength(3));
    expect(requests.every((url) => url.path == '/client-releases/manifest.json'), isTrue);
    await tester.pumpWidget(const SizedBox.shrink());

    final connected = AppState(storage: _StartupStorage(), vpn: _StartupVpn(VpnState.connected), client: client);
    addTearDown(connected.dispose);
    await connected.init();
    await tester.pump();
    expect(requests, hasLength(3));
  }, skip: clientReleasePlatform == null);

  test('ручная и фоновая проверки используют один незавершённый запрос', () async {
    final response = Completer<http.Response>();
    var requests = 0;
    final client = MockClient((_) {
      requests++;
      return response.future;
    });
    final app = AppState(client: client)..ready = true;
    addTearDown(app.dispose);
    final automatic = app.checkForUpdatesOnOpen();
    final manual = app.checkForUpdates();
    response.complete(http.Response('{}', 200));
    await automatic;
    expect(await manual, isNull);
    expect(requests, 1);
  }, skip: clientReleasePlatform == null);

  test('установщик скачивается по прямой ссылке и появляется только после проверки', () async {
    final temp = await Directory.systemTemp.createTemp('astat-installer-test');
    addTearDown(() => temp.delete(recursive: true));

    const bytes = [77, 90, 3, 4];
    final update = parseClientUpdate({
      'windows': {'version': '0.1.4', 'build': 5, 'sha256': sha256.convert(bytes).toString()},
    }, 'windows', 4)!;
    final invalid = MockClient((_) async => http.Response.bytes([77, 90], 200));
    await expectLater(saveClientInstaller(update, invalid, temp), throwsFormatException);
    expect(await temp.list().isEmpty, isTrue);
    final valid = MockClient((request) async {
      expect(request.url, update.installer);
      expect(request.followRedirects, isFalse);
      return http.Response.bytes(bytes, 200);
    });
    final file = await saveClientInstaller(update, valid, temp);
    expect(await file.readAsBytes(), bytes);
    expect(file.uri.pathSegments.last, 'AstatVPN-windows-5.exe');
    expect(await temp.list().length, 1);
  });
}
