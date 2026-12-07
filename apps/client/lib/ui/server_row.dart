import 'package:flutter/material.dart';

import '../core/models.dart';
import 'theme.dart';

class ServerRow extends StatelessWidget {
  const ServerRow({
    super.key,
    required this.server,
    required this.selected,
    required this.onTap,
    this.onLongPress,
    this.focusNode,
    this.subtitle,
    this.active = false,
  });

  /// Через этот сервер сейчас идёт подключение: отметка зелёная.
  final bool active;
  /// Подпись под именем; по умолчанию протокол (у «Авто» подписи нет).
  final String? subtitle;
  final ServerEntry server;
  final bool selected;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final FocusNode? focusNode;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    return Semantics(
      selected: selected,
      enabled: onTap != null,
      button: true,
      child: InkWell(
        onTap: onTap,
        onLongPress: onLongPress,
        focusNode: focusNode,
        canRequestFocus: onTap != null || onLongPress != null,
        child: Ink(
          color: selected ? c.surface2 : null,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
          child: Row(children: [
            Text(selected ? '>' : ' ', style: mono(active ? c.ok : c.text, 14, weight: FontWeight.w800)),
            const SizedBox(width: 10),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(server.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: mono(c.text, 14, weight: selected ? FontWeight.w700 : FontWeight.w500)),
                if (subtitle ?? (server.auto ? null : server.protocol) case final hint?)
                  Padding(padding: const EdgeInsets.only(top: 3), child: Text(hint, style: sans(c.muted, 12))),
              ]),
            ),
            ServerLatency(server: server),
          ]),
        ),
      ),
    );
  }
}

class ServerLatency extends StatelessWidget {
  const ServerLatency({super.key, required this.server});

  final ServerEntry server;

  @override
  Widget build(BuildContext context) {
    final ms = server.delayMs;
    final label = switch (ms) {
      _ when server.auto => 'авто',
      null => null,
      < 0 => 'нет ответа',
      _ => '$ms мс',
    };
    if (label == null) return const SizedBox.shrink();
    final c = context.c;
    return Padding(
      padding: const EdgeInsets.only(left: 8),
      child: Text(label, style: mono(ms != null && ms < 0 ? c.muted : c.text, 12, weight: FontWeight.w500)),
    );
  }
}
