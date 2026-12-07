import 'package:astatvpn/core/auto_pick.dart';
import 'package:astatvpn/core/error_text.dart';
import 'package:astatvpn/core/models.dart';
import 'package:astatvpn/ui/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

ServerEntry _json(String name, String address) => ServerEntry(
      id: name,
      name: name,
      protocol: 'vless',
      address: address,
      port: 443,
      full: {
        'outbounds': [
          {
            'tag': 'proxy',
            'protocol': 'vless',
            'settings': {
              'vnext': [
                {'address': address, 'port': 443}
              ]
            },
          },
          {'tag': 'direct', 'protocol': 'freedom'},
        ],
      },
    );

void main() {
  test('ошибки iOS и ядра превращаются в понятный текст, исходник уходит в подробности', () {
    final ios = describeError('The operation couldn’t be completed. (NEVPNConnectionErrorDomain, 12)');
    expect(ios.message, 'Подключение прервалось. Попробуйте ещё раз.');
    expect(ios.details, contains('NEVPNConnectionErrorDomain'));

    final timeout = describeError('Не удалось подключиться: dial tcp 1.2.3.4:443: i/o timeout');
    expect(timeout.message, startsWith('Сервер не отвечает'));
    expect(timeout.details, isNotNull);

    final plain = describeError('Без разрешения на VPN подключиться нельзя');
    expect(plain.message, 'Без разрешения на VPN подключиться нельзя');
    expect(plain.details, isNull);

    final unknown = describeError('core: something broke at 0x1f');
    expect(unknown.message, 'Не удалось подключиться. Попробуйте ещё раз.');
    expect(unknown.details, 'core: something broke at 0x1f');
  });

  test('длительность подключения, а не время суток', () {
    expect(formatDuration(const Duration(minutes: 12, seconds: 34)), '00:12:34');
    expect(formatDuration(const Duration(hours: 15, minutes: 57, seconds: 17)), '15:57:17');
    expect(formatDuration(const Duration(days: 1, hours: 3, seconds: 5)), '1 д 03:00:05');
  });

  test('«Авто» находит сервер подписки по тегу выхода', () {
    final nl = _json('🇳🇱 Netherlands', '10.0.0.1');
    final de = _json('🇩🇪 Germany', '10.0.0.2');
    final auto = ServerEntry(id: 'auto', name: '🇪🇺 Авто', protocol: 'Auto', address: '', port: 0, auto: true, full: {
      'outbounds': [
        {...(nl.full!['outbounds'] as List).first as Map<String, dynamic>, 'tag': 'proxy-0'},
        {...(de.full!['outbounds'] as List).first as Map<String, dynamic>, 'tag': 'proxy-1'},
      ],
    });
    final servers = [auto, nl, de];
    expect(autoPick(auto, servers, 'proxy-1'), de);
    expect(autoPick(auto, servers, 'proxy-0'), nl);
    expect(autoPick(auto, servers, 'proxy-9'), isNull);
    expect(autoPick(auto, servers, null), isNull);
    expect(autoPick(nl, servers, 'proxy-0'), isNull);
    // таблица для уведомления и Live Activity
    expect(autoNames(auto, servers), {'proxy-0': '🇳🇱 Netherlands', 'proxy-1': '🇩🇪 Germany'});
    expect(autoNames(nl, servers), isEmpty);

    // подписка обновилась и выход немного другой: совпадение по адресу и порту
    final changed = ServerEntry(id: 'auto', name: '🇪🇺 Авто', protocol: 'Auto', address: '', port: 0, auto: true, full: {
      'outbounds': [
        {
          'tag': 'proxy-0',
          'protocol': 'vless',
          'settings': {
            'vnext': [
              {'address': '10.0.0.2', 'port': 443, 'users': []}
            ]
          },
        },
      ],
    });
    expect(autoPick(changed, servers, 'proxy-0'), de);
  });
}
