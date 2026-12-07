import 'dart:convert';

import 'package:astatvpn/core/astat_api.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  test('российский телефон можно вводить с 8, 9, 7 и +7', () {
    for (final number in ['8 (900) 123-45-67', '9001234567', '79001234567', '+7 900 123-45-67']) {
      expect(normalizeLoginPhone(number), '+79001234567');
    }
  });

  test('международный код сохраняется, неполный ввод отклоняется', () {
    expect(normalizeLoginPhone('+49 151 23456789'), '+4915123456789');
    expect(() => normalizeLoginPhone('900 123'), throwsA(isA<ApiException>()));
  });
  test('пароль, регистрация и повторный звонок отправляют нормализованный номер', () async {
    final phones = <String>[];
    final api = AstatApi(client: MockClient((request) async {
      phones.add((jsonDecode(request.body) as Map)['phone'] as String);
      return http.Response('{"accessToken":"test","id":"call","retryInSec":0}', 200);
    }));
    await api.login('8 900 123-45-67', 'test');
    await api.startCall('900 123-45-67', 'register');
    await api.startCall('8 900 123-45-67', 'reset');
    expect(phones, List.filled(3, '+79001234567'));
  });
}
