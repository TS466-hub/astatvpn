import 'dart:async';

import 'package:astatvpn/core/app_state.dart';
import 'package:astatvpn/core/subscription_link.dart';
import 'package:astatvpn/main.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Uri link(String url) => Uri(scheme: 'astatvpn', host: 'add', queryParameters: {'url': url});

void main() {
  const subscription = 'https://sub.example.test/user?token=a%26b';
  test('ссылка проверяется и декодируется один раз', () {
    expect(subscriptionFromAppLink(link(subscription)), subscription);
    expect(subscriptionFromAppLink(link('http://example.test')), isNull);
    expect(subscriptionFromAppLink(link('https://me:password@example.test')), isNull);
    expect(subscriptionFromAppLink(Uri.parse('other://add?url=https://example.test')), isNull);
    expect(subscriptionFromAppLink(Uri.parse('astatvpn://add?url=https://example.test&url=https://another.test')), isNull);
  });

  testWidgets('ссылка до загрузки открывает подтверждение после загрузки клиента', (tester) async {
    final stream = StreamController<Uri>();
    final app = AppState();
    await tester.pumpWidget(AstatApp(app: app, links: stream.stream));
    stream.add(link(subscription));
    await tester.pump();
    expect(find.byType(AlertDialog), findsNothing);
    app.ready = true;
    await tester.pumpWidget(AstatApp(app: app, links: stream.stream));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byType(AlertDialog), findsOneWidget);
    expect(tester.widget<TextField>(find.byType(TextField)).controller!.text, subscription);
    expect(app.profiles, isEmpty);
    await tester.pumpWidget(const SizedBox.shrink());
    unawaited(stream.close());
    app.dispose();
  });
}
