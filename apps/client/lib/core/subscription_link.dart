/// Принимает только ссылку на подписку. Импорт выполняется после подтверждения.
String? subscriptionFromAppLink(Uri link) {
  if (link.scheme != 'astatvpn' || link.host != 'add' || link.userInfo.isNotEmpty || link.path.isNotEmpty) return null;
  final parameters = link.queryParametersAll['url'];
  if (parameters == null || parameters.length != 1) return null;
  final text = parameters.single;
  if (text.length > 8192) return null;
  final subscription = Uri.tryParse(text);
  if (subscription == null || subscription.scheme != 'https' || subscription.host.isEmpty || subscription.userInfo.isNotEmpty) return null;
  return text;
}
