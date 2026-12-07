import 'package:flutter/material.dart';

import 'theme.dart';

/// Основная кнопка: инвертированная, как на сайте. `ghost` — контурная.
class AstatButton extends StatelessWidget {
  const AstatButton(
    this.label, {
    super.key,
    this.onTap,
    this.ghost = false,
    this.small = false,
    this.loading = false,
    this.autofocus = false,
    this.focusNode,
  });
  final String label;
  final VoidCallback? onTap;
  final bool ghost;
  final bool small;
  final bool loading;
  final bool autofocus;
  final FocusNode? focusNode;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final enabled = onTap != null && !loading;
    final fg = ghost ? c.text : c.bg;
    return Semantics(
      button: true,
      enabled: enabled,
      label: label,
      excludeSemantics: true,
      child: Opacity(
        opacity: enabled || loading ? 1 : 0.4,
        child: Material(
          color: ghost ? Colors.transparent : c.text,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(radius), side: BorderSide(color: ghost ? c.border : c.text)),
          child: InkWell(
            onTap: enabled ? onTap : null,
            autofocus: autofocus,
            focusNode: focusNode,
            canRequestFocus: onTap != null,
            focusColor: ghost ? null : c.bg.withValues(alpha: Theme.of(context).focusColor.a),
            borderRadius: BorderRadius.circular(radius),
            child: Container(
              constraints: BoxConstraints(minHeight: small ? 38 : 52),
              padding: EdgeInsets.symmetric(horizontal: small ? 14 : 20, vertical: 8),
              alignment: Alignment.center,
              child: loading
                  ? SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: fg))
                  : Text(label, textAlign: TextAlign.center, style: mono(fg, small ? 13 : 14, weight: FontWeight.w700)),
            ),
          ),
        ),
      ),
    );
  }
}

/// Блок с тонкой рамкой.
class Panel extends StatelessWidget {
  const Panel({super.key, required this.child, this.onTap, this.focusNode, this.padding = const EdgeInsets.all(14)});
  final Widget child;
  final VoidCallback? onTap;
  final FocusNode? focusNode;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final content = Padding(padding: padding, child: child);
    return Material(
      color: c.surface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(radius), side: BorderSide(color: c.border)),
      clipBehavior: Clip.antiAlias,
      child: onTap == null ? content : InkWell(onTap: onTap, focusNode: focusNode, child: content),
    );
  }
}

class SectionTitle extends StatelessWidget {
  const SectionTitle(this.text, {super.key, this.trailing});
  final String text;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(2, 22, 2, 8),
        child: Row(children: [
          Expanded(child: Text(text.toUpperCase(), style: mono(context.c.muted, 11, weight: FontWeight.w700, spacing: 1.4))),
          ?trailing,
        ]),
      );
}

/// Строка настройки с подписью и элементом справа.
class SettingRow extends StatelessWidget {
  const SettingRow({super.key, required this.title, this.subtitle, this.trailing, this.onTap, this.focusNode});
  final String title;
  final String? subtitle;
  final Widget? trailing;
  final VoidCallback? onTap;
  final FocusNode? focusNode;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    return InkWell(
      onTap: onTap,
      focusNode: focusNode,
      canRequestFocus: onTap != null,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
        child: Row(children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title, style: mono(c.text, 14, weight: FontWeight.w500)),
              if (subtitle != null) Padding(padding: const EdgeInsets.only(top: 4), child: Text(subtitle!, style: sans(c.muted, 13, height: 1.35))),
            ]),
          ),
          if (trailing != null) Padding(padding: const EdgeInsets.only(left: 12), child: trailing!),
        ]),
      ),
    );
  }
}

/// Переключатель в виде `[x]` / `[ ]`.
class Check extends StatelessWidget {
  const Check(this.value, {super.key});
  final bool value;

  @override
  Widget build(BuildContext context) => Semantics(
        checked: value,
        child: Text(value ? '[x]' : '[ ]', style: mono(value ? context.c.text : context.c.muted, 15, weight: FontWeight.w700)),
      );
}

class RowsPanel extends StatelessWidget {
  const RowsPanel({super.key, required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Panel(
        padding: EdgeInsets.zero,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (var i = 0; i < children.length; i++) ...[if (i > 0) Divider(color: context.c.border), children[i]],
          ],
        ),
      );
}

/// Кнопки окна подтверждения в общем стиле: контурная «отмена» и залитое действие.
List<Widget> dialogActions(BuildContext dialog, {required String cancel, required String confirm}) => [
      Row(children: [
        Expanded(child: AstatButton(cancel, ghost: true, small: true, onTap: () => Navigator.of(dialog).pop(false))),
        const SizedBox(width: 10),
        Expanded(child: AstatButton(confirm, small: true, onTap: () => Navigator.of(dialog).pop(true))),
      ]),
    ];

void toast(BuildContext context, String text) {
  final m = ScaffoldMessenger.maybeOf(context);
  m?.hideCurrentSnackBar();
  m?.showSnackBar(SnackBar(content: Text(text), duration: const Duration(seconds: 4)));
}

/// Ограничивает ширину содержимого на планшетах и компьютерах.
class PageBody extends StatelessWidget {
  const PageBody({super.key, required this.children, this.padding = const EdgeInsets.fromLTRB(16, 4, 16, 24), this.maxWidth = 560});
  final List<Widget> children;
  final EdgeInsets padding;
  final double maxWidth;

  @override
  Widget build(BuildContext context) => Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: maxWidth),
          child: ListView(padding: padding, children: children),
        ),
      );
}

String formatBytes(int bytes) {
  const units = ['Б', 'КБ', 'МБ', 'ГБ', 'ТБ'];
  var v = bytes.toDouble();
  var i = 0;
  while (v >= 1024 && i < units.length - 1) {
    v /= 1024;
    i++;
  }
  return '${v >= 100 || i == 0 ? v.toStringAsFixed(0) : v.toStringAsFixed(1)} ${units[i]}';
}

/// Длительность подключения: «00:12:34», после суток «1 д 03:12:34».
String formatDuration(Duration d) {
  String two(int n) => n.toString().padLeft(2, '0');
  final clock = '${two(d.inHours % 24)}:${two(d.inMinutes % 60)}:${two(d.inSeconds % 60)}';
  return d.inDays > 0 ? '${d.inDays} д $clock' : clock;
}

/// Срок подписки больше 10 лет показываем как бессрочный, а не «11304 дня».
const lifetimeDays = 3650;

/// «1 день», «2 дня», «5 дней».
String plural(int n, String one, String few, String many) {
  final a = n.abs() % 100, b = a % 10;
  if (a > 10 && a < 20) return '$n $many';
  if (b == 1) return '$n $one';
  if (b >= 2 && b <= 4) return '$n $few';
  return '$n $many';
}
