/// Понятный текст ошибки для человека и исходный текст для «Подробнее».
class ErrorText {
  const ErrorText(this.message, {this.details});
  final String message;

  /// Исходная техническая причина. null — показывать нечего, сообщение уже исходное.
  final String? details;
}

final _technical = RegExp(
  r'(Domain|Error|error|failed|code|код \d|\(\w+, ?-?\d+\)|[a-z_]+\.[a-z_]+|://|\b0x[0-9a-f]+|: [a-z])',
);

/// Переводит ошибку подключения на простой русский. Технические подробности остаются в `details`.
ErrorText describeError(String raw) {
  final text = raw.trim();
  final lower = text.toLowerCase();
  ErrorText human(String message) => ErrorText(message, details: text == message ? null : text);

  if (lower.contains('timeout') || lower.contains('timed out') || lower.contains('deadline exceeded') || lower.contains('не отвечает')) {
    return human('Сервер не отвечает. Попробуйте ещё раз или выберите другой сервер.');
  }
  if (lower.contains('no such host') || lower.contains('lookup ') || lower.contains('network is unreachable') ||
      lower.contains('нет сети') || lower.contains('no route to host')) {
    return human('Нет связи с интернетом или сервер недоступен. Проверьте сеть и попробуйте ещё раз.');
  }
  if (lower.contains('connection refused') || lower.contains('connection reset') || lower.contains('reality')) {
    return human('Сервер отклонил подключение. Попробуйте ещё раз или выберите другой сервер.');
  }
  if (lower.contains('nevpnconnectionerrordomain') || lower.contains('расширение подключения') || lower.contains('plugin')) {
    return human('Подключение прервалось. Попробуйте ещё раз.');
  }
  if (lower.contains('ipc failed') || lower.contains('система не дала') || lower.contains('nevpnerrordomain')) {
    return human('Система не дала включить VPN. Попробуйте ещё раз.');
  }
  if (lower.contains('конфигурация') || lower.contains('config') || lower.contains('json')) {
    return human('Настройки сервера не подошли. Обновите подписку и попробуйте ещё раз.');
  }
  // уже понятный русский текст без технических вставок показываем как есть
  if (!_technical.hasMatch(text) && RegExp(r'[а-яё]', caseSensitive: false).hasMatch(text) && text.length <= 160) {
    return ErrorText(text);
  }
  return human('Не удалось подключиться. Попробуйте ещё раз.');
}
