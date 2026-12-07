import 'dart:convert';

import 'models.dart';

/// Находит сервер подписки, который сейчас выбрал балансировщик «Авто».
///
/// Ядро сообщает только тег выхода (`proxy-1`). В конфигурации «Авто» каждый такой выход — копия
/// выхода `proxy` одного из обычных серверов той же подписки, поэтому ищем совпадение по содержимому,
/// а если его нет (подписка обновилась), то по протоколу, адресу и порту.
ServerEntry? autoPick(ServerEntry auto, List<ServerEntry> servers, String? tag) {
  final full = auto.full;
  if (!auto.auto || full == null || tag == null || tag.isEmpty) return null;
  final outbounds = full['outbounds'];
  if (outbounds is! List) return null;
  final picked = outbounds.whereType<Map>().where((o) => o['tag'] == tag).firstOrNull;
  if (picked == null) return null;
  final key = _canonical(picked);
  final endpoint = _endpoint(picked);
  ServerEntry? byEndpoint;
  for (final s in servers) {
    if (s.auto) continue;
    final candidate = _proxyOf(s);
    if (candidate == null) continue;
    if (_canonical(candidate) == key) return s;
    if (byEndpoint == null && endpoint != null && _endpoint(candidate) == endpoint) byEndpoint = s;
  }
  return byEndpoint;
}

/// Для каждого выхода «Авто» (`proxy-N`) — имя сервера подписки, на который он указывает.
/// Нужно платформе: уведомление (Android) и Live Activity (iOS) показывают страну без экрана приложения.
Map<String, String> autoNames(ServerEntry auto, List<ServerEntry> servers) {
  final outbounds = auto.full?['outbounds'];
  if (!auto.auto || outbounds is! List) return const {};
  final result = <String, String>{};
  for (final o in outbounds.whereType<Map>()) {
    final tag = o['tag'];
    if (tag is! String || !tag.startsWith('proxy-')) continue;
    final picked = autoPick(auto, servers, tag);
    if (picked != null) result[tag] = picked.name;
  }
  return result;
}

Map? _proxyOf(ServerEntry s) {
  if (s.outbound != null) return s.outbound;
  final outbounds = s.full?['outbounds'];
  if (outbounds is! List) return null;
  final list = outbounds.whereType<Map>().toList();
  return list.where((o) => o['tag'] == 'proxy').firstOrNull ??
      list.where((o) => !const {'freedom', 'blackhole', 'dns', 'loopback'}.contains(o['protocol'])).firstOrNull;
}

String _canonical(Map outbound) {
  Object? sort(Object? v) => switch (v) {
        Map m => {for (final k in (m.keys.map((k) => k.toString()).toList()..sort())) if (k != 'tag') k: sort(m[k])},
        List l => l.map(sort).toList(),
        _ => v,
      };
  return jsonEncode(sort(outbound));
}

String? _endpoint(Map outbound) {
  final settings = outbound['settings'];
  if (settings is! Map) return null;
  Map? server = settings;
  for (final list in [settings['vnext'], settings['servers']]) {
    if (list is List && list.isNotEmpty && list.first is Map) server = list.first as Map;
  }
  final address = server?['address'], port = server?['port'];
  if (address == null || port == null) return null;
  return '${outbound['protocol']}|$address|$port';
}
