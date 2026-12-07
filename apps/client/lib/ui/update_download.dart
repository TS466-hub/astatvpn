import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/app_state.dart';
import '../core/client_updates.dart';
import '../core/vpn.dart';
import 'widgets.dart';

Future<void> startUpdateDownload(BuildContext context, AppState app, ClientUpdate update) async {
  if (app.downloadingUpdate) return;
  try {
    await app.installUpdate(update);
  } on PlatformException catch (e) {
    if (context.mounted) toast(context, e.message ?? 'Не удалось установить обновление');
  } on FormatException catch (e) {
    if (context.mounted) toast(context, e.message);
  } on VpnException catch (e) {
    if (context.mounted) toast(context, e.message);
  } catch (_) {
    if (context.mounted) toast(context, 'Не удалось скачать или установить обновление. Попробуйте ещё раз.');
  }
}
