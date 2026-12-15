import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../../data/db/database.dart' show newUid;
import '../../data/remote/failover_api.dart';
import '../../data/remote/lp_api.dart';
import '../server/local_server.dart';

/// What to do when a downloaded song belongs to an album.
enum AlbumPrompt {
  /// Ask every time (default).
  ask,

  /// Always download only the chosen song.
  single,

  /// Always download the whole album.
  album;

  static AlbumPrompt parse(String? name) =>
      values.firstWhere((v) => v.name == name, orElse: () => ask);
}

/// When the songs added on the other devices of the account are downloaded.
enum AutoDownload {
  /// As soon as the server is reachable (default).
  always,

  /// Only on Wi-Fi (or cable), not on mobile data.
  wifi,

  /// Never by itself: only with "Scarica ora".
  never;

  static AutoDownload parse(String? name) =>
      values.firstWhere((v) => v.name == name, orElse: () => always);
}

/// What the player does when an album or a playlist is over: it never just
/// stops.
enum QueueEnd {
  /// Plays it again from the first song (default).
  restart,

  /// Goes on with the whole library, in a random order.
  shuffle;

  static QueueEnd parse(String? name) =>
      values.firstWhere((v) => v.name == name, orElse: () => restart);
}

@immutable
class AppSettings {
  const AppSettings({
    this.serverUrl = '',
    this.apiKey = '',
    this.albumPrompt = AlbumPrompt.ask,
    this.accountName = '',
    this.autoDownload = AutoDownload.always,
    this.deviceId = '',
    this.queueEnd = QueueEnd.restart,
    this.usageStats,
  });

  final String serverUrl;
  final String apiKey;
  final AlbumPrompt albumPrompt;

  /// Sync account ("Luca"); empty = not signed in, nothing is synced.
  final String accountName;
  final AutoDownload autoDownload;

  /// Random id of this installation, generated once.
  final String deviceId;
  final QueueEnd queueEnd;

  /// Whether the usage statistics may be sent; null = not asked yet.
  final bool? usageStats;

  bool get isServerConfigured => serverUrl.isNotEmpty && apiKey.isNotEmpty;
  bool get isSignedIn => accountName.isNotEmpty;

  AppSettings copyWith({
    String? serverUrl,
    String? apiKey,
    AlbumPrompt? albumPrompt,
    String? accountName,
    AutoDownload? autoDownload,
    QueueEnd? queueEnd,
    bool? usageStats,
  }) => AppSettings(
    serverUrl: serverUrl ?? this.serverUrl,
    apiKey: apiKey ?? this.apiKey,
    albumPrompt: albumPrompt ?? this.albumPrompt,
    accountName: accountName ?? this.accountName,
    autoDownload: autoDownload ?? this.autoDownload,
    deviceId: deviceId,
    queueEnd: queueEnd ?? this.queueEnd,
    usageStats: usageStats ?? this.usageStats,
  );
}

/// Persists the settings: the API key in the secure storage (Keychain on
/// iOS), the rest in shared preferences.
class SettingsStore {
  static const _serverUrlKey = 'server_url';
  static const _albumPromptKey = 'album_prompt';
  static const _apiKeyKey = 'api_key';
  static const _accountKey = 'account_name';
  static const _autoDownloadKey = 'auto_download';
  static const _deviceIdKey = 'device_id';
  static const _queueEndKey = 'queue_end';
  static const _usageStatsKey = 'usage_stats';

  final _secure = const FlutterSecureStorage();

  Future<AppSettings> load() async {
    final prefs = await SharedPreferences.getInstance();
    String? apiKey;
    try {
      apiKey = await _secure.read(key: _apiKeyKey);
    } catch (e) {
      debugPrint('Secure storage not readable: $e');
    }
    var deviceId = prefs.getString(_deviceIdKey) ?? '';
    if (deviceId.isEmpty) {
      deviceId = newUid();
      await prefs.setString(_deviceIdKey, deviceId);
    }
    return AppSettings(
      serverUrl: prefs.getString(_serverUrlKey) ?? '',
      apiKey: apiKey ?? '',
      albumPrompt: AlbumPrompt.parse(prefs.getString(_albumPromptKey)),
      accountName: prefs.getString(_accountKey) ?? '',
      autoDownload: AutoDownload.parse(prefs.getString(_autoDownloadKey)),
      deviceId: deviceId,
      queueEnd: QueueEnd.parse(prefs.getString(_queueEndKey)),
      usageStats: prefs.getBool(_usageStatsKey),
    );
  }

  Future<void> save(AppSettings s) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_serverUrlKey, s.serverUrl);
    await prefs.setString(_albumPromptKey, s.albumPrompt.name);
    await prefs.setString(_accountKey, s.accountName);
    await prefs.setString(_autoDownloadKey, s.autoDownload.name);
    await prefs.setString(_queueEndKey, s.queueEnd.name);
    if (s.usageStats case final on?) await prefs.setBool(_usageStatsKey, on);
    await _secure.write(key: _apiKeyKey, value: s.apiKey);
  }
}

/// Overridden in main() with the settings loaded at startup.
final initialSettingsProvider = Provider<AppSettings>((ref) => const AppSettings());

/// Null in tests: nothing is persisted.
final settingsStoreProvider = Provider<SettingsStore?>((ref) => null);

final settingsProvider = NotifierProvider<SettingsController, AppSettings>(SettingsController.new);

class SettingsController extends Notifier<AppSettings> {
  @override
  AppSettings build() => ref.watch(initialSettingsProvider);

  Future<void> update(AppSettings value) async {
    state = value;
    await ref.read(settingsStoreProvider)?.save(value);
  }

  Future<void> setServer(String url, String apiKey) =>
      update(state.copyWith(serverUrl: serverList(url).join(', '), apiKey: apiKey.trim()));

  Future<void> setAlbumPrompt(AlbumPrompt prompt) => update(state.copyWith(albumPrompt: prompt));

  /// Signs in to (or with '' out of) a sync account.
  Future<void> setAccount(String name) => update(
    state.copyWith(accountName: name.split(RegExp(r'\s+')).where((w) => w.isNotEmpty).join(' ')),
  );

  Future<void> setAutoDownload(AutoDownload value) => update(state.copyWith(autoDownload: value));

  Future<void> setQueueEnd(QueueEnd value) => update(state.copyWith(queueEnd: value));

  Future<void> setUsageStats(bool value) => update(state.copyWith(usageStats: value));
}

/// The server API for the current settings.
final apiProvider = Provider<LpApi>((ref) {
  // Only the connection fields: changing other settings must not close the
  // HTTP client of a running download.
  final (url, key) = ref.watch(settingsProvider.select((s) => (s.serverUrl, s.apiKey)));
  if (url.isEmpty || key.isEmpty) return const UnconfiguredApi();
  final client = http.Client();
  ref.onDispose(client.close);
  // The PCs with the server, the one with the library first; on a PC its
  // own server last.
  final urls = serverList(url);
  if (LocalServer.installed && !urls.any(_isLocal)) urls.add(LocalServer.address);
  final servers = [for (final u in urls) HttpLpApi(baseUrl: u, apiKey: key, client: client)];
  return servers.length == 1 ? servers.single : FailoverLpApi(servers);
});

bool _isLocal(String url) {
  final host = Uri.tryParse(url)?.host;
  return host == '127.0.0.1' || host == 'localhost';
}
