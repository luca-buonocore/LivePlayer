import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications_windows/flutter_local_notifications_windows.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../data/remote/failover_api.dart';
import '../../data/remote/remote_models.dart';
import '../settings/settings.dart';
import 'releases.dart';

/// The notifications of the system about new releases; null in tests and
/// where there are none.
final releaseNotifierProvider = Provider<ReleaseNotifier?>((ref) => null);

/// What [main] gives to [releaseNotifierProvider].
ReleaseNotifier? systemReleaseNotifier(Ref ref) {
  if (Platform.isWindows) return WindowsReleaseNotifier();
  if (Platform.isIOS) {
    final (urls, key) = ref.watch(settingsProvider.select((s) => (s.serverUrl, s.apiKey)));
    final notifier = IosReleaseNotifier();
    unawaited(notifier.configure(urls, key, ref.watch(favoritesAccountProvider)));
    return notifier;
  }
  return null;
}

({String title, String body}) releaseText(AlbumSummary r) =>
    (title: r.artist, body: '${r.kindLabel} appena uscito: ${r.name}. Vuoi scaricarlo?');

abstract class ReleaseNotifier {
  /// Asked when the first artist gets the heart, not at the first start.
  Future<void> askPermission();

  /// The releases to ask about now: each is notified once; [quiet]: the
  /// user is looking at the app, no need to.
  Future<void> update(List<AlbumSummary> releases, {required bool quiet});
}

class WindowsReleaseNotifier implements ReleaseNotifier {
  final _plugin = FlutterLocalNotificationsWindows();
  Future<bool>? _ready;

  static const _notifiedKey = 'releases_notified';

  Future<bool> _start() => _plugin.initialize(
    settings: const WindowsInitializationSettings(
      appName: 'LivePlayer',
      appUserModelId: 'com.luca.LivePlayer',
      guid: '6f0c5b7e-52a7-4d0e-9a3b-8d2f1c94e0b6',
      groupName: 'releases',
    ),
    onDidReceiveNotificationResponse: (_) => unawaited(_showWindow()),
  );

  static Future<void> _showWindow() async {
    try {
      await const MethodChannel('liveplayer/window').invokeMethod<void>('show');
    } on Exception catch (e) {
      debugPrint('Window not shown: $e');
    }
  }

  @override
  Future<void> askPermission() async {}

  @override
  Future<void> update(List<AlbumSummary> releases, {required bool quiet}) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final known = prefs.getStringList(_notifiedKey) ?? const [];
      final fresh = [
        for (final r in releases)
          if (!known.contains(r.albumId)) r,
      ];
      if (fresh.isEmpty) return;
      if (!quiet) {
        if (!await (_ready ??= _start())) return;
        for (final r in fresh) {
          final (:title, :body) = releaseText(r);
          await _plugin.show(id: int.parse(r.albumId) & 0x7fffffff, title: title, body: body);
        }
      }
      final all = [...known, for (final r in fresh) r.albumId];
      await prefs.setStringList(
        _notifiedKey,
        all.length > 500 ? all.sublist(all.length - 500) : all,
      );
    } on Object catch (e) {
      debugPrint('Notification not shown: $e'); // the question is in the app
    }
  }
}

/// iPhone: the notifications are in ios/Runner/ReleaseChecker (AppDelegate),
/// which also looks for new releases by itself while the app is closed, when
/// iOS lets it. So it has to know the server.
class IosReleaseNotifier implements ReleaseNotifier {
  static const _channel = MethodChannel('liveplayer/releases');

  Future<void> _call(String method, [Object? arguments]) async {
    try {
      await _channel.invokeMethod<void>(method, arguments);
    } on Exception catch (e) {
      debugPrint('Releases: $method failed: $e');
    }
  }

  Future<void> configure(String urls, String key, String account) => _call('configure', {
    // The server of the account is the first one (see FailoverLpApi).
    'server': serverList(urls).firstOrNull ?? '',
    'key': key,
    'account': Uri.encodeComponent(account),
  });

  @override
  Future<void> askPermission() => _call('askPermission');

  @override
  Future<void> update(List<AlbumSummary> releases, {required bool quiet}) => _call('update', {
    'quiet': quiet,
    'releases': jsonEncode([
      for (final r in releases)
        {'albumId': r.albumId, 'name': r.name, 'artist': r.artist, 'recordType': r.recordType},
    ]),
  });
}
