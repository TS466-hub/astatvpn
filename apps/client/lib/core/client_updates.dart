import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import 'astat_api.dart';
import 'vpn_desktop.dart';

const appVersion = '0.1.21';
const appBuildNumber = 22;
const _extensions = {'android': 'apk', 'macos': 'dmg', 'windows': 'exe'};
const _updates = MethodChannel('astat/updates');

String? get clientReleasePlatform {
  if (Platform.isAndroid) return 'android';
  if (Platform.isWindows) return 'windows';
  if (Platform.isMacOS) return 'macos';
  return null;
}

class ClientUpdate {
  const ClientUpdate({required this.version, required this.notes, required this.installer, this.checksum});
  final String version;
  final String notes;
  final Uri installer;
  final String? checksum;
  String get filename => installer.pathSegments.last;
}

ClientUpdate? parseClientUpdate(Object? manifest, String platform, int currentBuild) {
  if (manifest is! Map) throw const FormatException('Неверный список версий');
  final extension = _extensions[platform];
  if (extension == null) return null;
  final release = manifest[platform];
  if (release == null) return null;
  if (release is! Map || release['build'] is! int || release['version'] is! String) {
    throw const FormatException('Неверная версия приложения');
  }
  final build = release['build'] as int;
  final version = release['version'] as String;
  if (build < 1 || !RegExp(r'^\d+\.\d+\.\d+$').hasMatch(version)) {
    throw const FormatException('Неверная версия приложения');
  }
  if (build <= currentBuild) return null;
  final notes = release['notes'];
  final checksum = release['sha256'];
  return ClientUpdate(
    version: version,
    notes: notes is String ? notes : '',
    installer: Uri.parse('$astatSite/client-releases/AstatVPN-$platform-$build.$extension'),
    checksum: checksum is String && RegExp(r'^[0-9a-f]{64}$').hasMatch(checksum) ? checksum : null,
  );
}

Future<ClientUpdate?> checkClientUpdate(http.Client client, String platform) async {
  final response = await client.get(Uri.parse('$astatSite/client-releases/manifest.json')).timeout(const Duration(seconds: 8));
  if (response.statusCode != 200 || response.bodyBytes.length > 64 * 1024) {
    throw const FormatException('Список версий недоступен');
  }
  return parseClientUpdate(jsonDecode(utf8.decode(response.bodyBytes)), platform, appBuildNumber);
}

Future<void> installClientUpdate(ClientUpdate update, http.Client client) async {
  final checksum = update.checksum;
  if (checksum == null) throw const FormatException('Нет контрольной суммы установщика');
  if (Platform.isAndroid) {
    await _updates.invokeMethod<void>('downloadAndInstall', {'filename': update.filename, 'sha256': checksum});
    return;
  }
  final directory = await getDownloadsDirectory();
  if (directory == null) throw const FileSystemException('Папка загрузок недоступна');
  final installer = await saveClientInstaller(update, client, directory);
  if (Platform.isWindows) {
    await launchWindowsUpdate(installer.path);
  } else if (Platform.isMacOS) {
    await _updates.invokeMethod<void>('install', {'path': installer.path});
  }
}

Future<File> saveClientInstaller(ClientUpdate update, http.Client client, Directory directory) async {
  final checksum = update.checksum;
  if (checksum == null) throw const FormatException('Нет контрольной суммы установщика');
  final sep = Platform.pathSeparator;
  final stem = update.filename.substring(0, update.filename.lastIndexOf('.'));
  final extension = update.filename.substring(stem.length);
  var destination = File('${directory.path}$sep${update.filename}');
  for (var suffix = 2; await destination.exists(); suffix++) {
    if ((await sha256.bind(destination.openRead()).first).toString() == checksum) return destination;
    destination = File('${directory.path}$sep$stem ($suffix)$extension');
  }

  final staging = await directory.createTemp('.astat-download-');
  try {
    final draft = File('${staging.path}${sep}installer');
    final request = http.Request('GET', update.installer)..followRedirects = false;
    final response = await client.send(request).timeout(const Duration(seconds: 20));
    if (response.statusCode != 200) {
      throw const HttpException('Установщик недоступен');
    }
    final sink = draft.openWrite();
    try {
      await sink.addStream(response.stream.timeout(const Duration(seconds: 45)));
    } finally {
      await sink.close();
    }
    if ((await sha256.bind(draft.openRead()).first).toString() != checksum) {
      throw const FormatException('Контрольная сумма установщика не совпала');
    }
    return await draft.rename(destination.path);
  } finally {
    await staging.delete(recursive: true);
  }
}
