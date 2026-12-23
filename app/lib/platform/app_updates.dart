import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

const _repo = 'github.com/oshriagronov/rust-note';
const _timeout = Duration(seconds: 15);
const _automaticKey = 'updates.automatic';
const _lastCheckKey = 'updates.lastCheck';
const _maxApkBytes = 200 * 1024 * 1024;
final _preferences = SharedPreferencesAsync();
bool _installing = false;

Future<bool> automaticUpdateChecks() async =>
    await _preferences.getBool(_automaticKey) ?? false;

Future<void> setAutomaticUpdateChecks(bool enabled) =>
    _preferences.setBool(_automaticKey, enabled);

class AppRelease {
  const AppRelease(this.version, this.asset, this.size);

  final String version;
  final Uri asset;
  final int size;
}

List<int> _versionParts(String version) {
  if (!RegExp(r'^[0-9]+\.[0-9]+\.[0-9]+$').hasMatch(version)) {
    throw const FormatException('Invalid app version');
  }
  return version.split('.').map(int.parse).toList();
}

AppRelease? parseAppRelease(
  Map<String, dynamic> release,
  String installed, {
  required bool android,
}) {
  if (release['draft'] == true || release['prerelease'] == true) return null;
  final tag = release['tag_name'] as String;
  if (!tag.startsWith('v')) throw const FormatException('Invalid release tag');
  final version = tag.substring(1);
  final latest = _versionParts(version);
  final current = _versionParts(installed);
  var comparison = 0;
  for (var i = 0; i < latest.length && comparison == 0; i++) {
    comparison = latest[i].compareTo(current[i]);
  }
  if (comparison <= 0) return null;

  final name = 'rust-note-$tag.${android ? 'apk' : 'ipa'}';
  final asset = Uri.https(
    'github.com',
    '/oshriagronov/rust-note/releases/download/$tag/$name',
  );
  for (final item in release['assets'] as List) {
    final size = item['size'];
    if (item['name'] == name &&
        item['browser_download_url'] == asset.toString() &&
        size is int &&
        size > 0 &&
        (!android || size <= _maxApkBytes)) {
      return AppRelease(version, asset, size);
    }
  }
  throw const FormatException('No matching release package');
}

Future<AppRelease?> checkForAppUpdate({bool automatic = false}) async {
  final client = HttpClient()..connectionTimeout = _timeout;
  try {
    if (automatic) {
      if (!await automaticUpdateChecks()) return null;
      final now = DateTime.now().millisecondsSinceEpoch;
      final last = await _preferences.getInt(_lastCheckKey);
      if (last != null &&
          last <= now &&
          now - last < const Duration(days: 1).inMilliseconds) {
        return null;
      }
      await _preferences.setInt(_lastCheckKey, now);
    }
    final installed = await PackageInfo.fromPlatform();
    final request = await client
        .getUrl(
          Uri.https(
            'api.github.com',
            '/repos/oshriagronov/rust-note/releases/latest',
          ),
        )
        .timeout(_timeout);
    request.headers.set(
      HttpHeaders.acceptHeader,
      'application/vnd.github+json',
    );
    final response = await request.close().timeout(_timeout);
    if (response.statusCode != HttpStatus.ok) {
      throw HttpException('GitHub returned ${response.statusCode}');
    }
    final body = await utf8.decoder.bind(response).join().timeout(_timeout);
    return parseAppRelease(
      jsonDecode(body) as Map<String, dynamic>,
      installed.version,
      android: Platform.isAndroid,
    );
  } finally {
    client.close(force: true);
  }
}

Future<void> openSideStoreUpdate(AppRelease release) async {
  final uri = Uri.parse(
    'sidestore://install?url=${Uri.encodeComponent(release.asset.toString())}',
  );
  try {
    if (await launchUrl(uri, mode: LaunchMode.externalApplication)) return;
  } on PlatformException {
    // Open the setup guide when SideStore cannot handle the link.
  }
  if (!await launchUrl(
    Uri.parse('https://$_repo/blob/main/docs/install-ipad.md'),
    mode: LaunchMode.externalApplication,
  )) {
    throw StateError('Cannot open SideStore or its setup guide');
  }
}

Future<bool> installAndroidUpdate(
  AppRelease release,
  void Function(double) onProgress,
) async {
  if (_installing) throw StateError('An Android update is already in progress');
  _installing = true;
  try {
    await _downloadAndroidUpdate(release, onProgress);
    return await const MethodChannel('org.rustnote/updates')
            .invokeMethod<bool>('install') ??
        false;
  } finally {
    _installing = false;
  }
}

Future<void> _downloadAndroidUpdate(
  AppRelease release,
  void Function(double) onProgress,
) async {
  final cache = await getTemporaryDirectory();
  final directory = await Directory('${cache.path}/app-updates').create();
  final partial = File('${directory.path}/download.part');
  final apk = File('${directory.path}/update.apk');
  final client = HttpClient()..connectionTimeout = _timeout;
  try {
    final request = await client.getUrl(release.asset).timeout(_timeout);
    final response = await request.close().timeout(_timeout);
    if (response.statusCode != HttpStatus.ok) {
      throw HttpException('APK download returned ${response.statusCode}');
    }
    var received = 0;
    final output = await partial.open(mode: FileMode.write);
    try {
      await for (final chunk in response.timeout(_timeout)) {
        received += chunk.length;
        if (received > release.size) {
          throw const FormatException('Oversized APK');
        }
        await output.writeFrom(chunk);
        onProgress(received / release.size);
      }
    } finally {
      await output.close();
    }
    if (received != release.size) throw const FormatException('Incomplete APK');
    await partial.rename(apk.path);
  } finally {
    client.close(force: true);
    if (await partial.exists()) await partial.delete();
  }
}
