import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;

import '../settings/settings.dart';

/// The server installed with the app on Windows (server\liveplayer-server.exe
/// next to the app): every PC of the account searches and downloads for the
/// phones, so they get songs while at least one PC is on. It also starts by
/// itself at Windows login (installer); the app makes sure it runs with the
/// key of its settings.
class LocalServer {
  LocalServer._();

  static const port = 8787;
  static const address = 'http://127.0.0.1:$port';

  /// Where the server keeps its files (same as server\launcher.py).
  static Directory get root => Directory(
    '${Platform.environment['LOCALAPPDATA'] ?? Directory.systemTemp.path}'
    r'\LivePlayer\server',
  );

  static File get _exe => File(
    '${File(Platform.resolvedExecutable).parent.path}'
    r'\server\liveplayer-server.exe',
  );

  /// The server came with this app (the installer; not a debug build).
  static bool get installed => Platform.isWindows && _exe.existsSync();

  static File get cookies => File('${root.path}\\youtube_cookies.txt');

  static File get _env => File('${root.path}\\.env');

  /// A new random key, for a PC that becomes the first server.
  static String newKey() {
    final r = Random.secure();
    return base64Url.encode(List.generate(24, (_) => r.nextInt(256))).replaceAll('=', '');
  }

  static Future<bool> _healthy() async {
    try {
      final res = await http.get(Uri.parse('$address/health')).timeout(const Duration(seconds: 2));
      return res.statusCode == 200;
    } catch (_) {
      return false;
    }
  }

  /// Runs the server with [apiKey] (started again if the key changed).
  static Future<void> ensureRunning(String apiKey) async {
    if (!installed || apiKey.isEmpty) return;
    try {
      await root.create(recursive: true);
      final env = 'LP_API_KEY=$apiKey\n';
      final changed = !await _env.exists() || await _env.readAsString() != env;
      if (changed) await _env.writeAsString(env);
      if (await _healthy()) {
        if (!changed) return;
        await Process.run('taskkill', ['/IM', 'liveplayer-server.exe', '/F']);
        await Future<void>.delayed(const Duration(seconds: 1));
      }
      await Process.start(
        _exe.path,
        const [],
        mode: ProcessStartMode.detached,
        workingDirectory: _exe.parent.path,
      );
    } catch (e) {
      debugPrint('Local server not started: $e');
    }
  }

  /// This PC's address on Tailscale (to type on the phone), if any.
  static Future<String?> tailscaleAddress() async {
    try {
      final r = await Process.run('tailscale', ['ip', '-4']);
      final ip = (r.stdout as String).trim().split('\n').first.trim();
      return ip.isEmpty ? null : 'http://$ip:$port';
    } catch (_) {
      return null;
    }
  }

  /// Uses [file] (cookies.txt of a YouTube account, Netscape format) for the
  /// downloads of this PC.
  static Future<void> importCookies(File file) async {
    await root.create(recursive: true);
    await file.copy(cookies.path);
  }

  static Future<void> removeCookies() async {
    if (await cookies.exists()) await cookies.delete();
  }
}

/// Keeps the local server running with the key of the settings.
final localServerProvider = Provider<void>((ref) {
  if (!LocalServer.installed) return;
  ref.listen(
    settingsProvider.select((s) => s.apiKey),
    (_, key) => unawaited(LocalServer.ensureRunning(key)),
    fireImmediately: true,
  );
});
