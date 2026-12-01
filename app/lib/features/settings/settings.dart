import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../../data/remote/lp_api.dart';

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

@immutable
class AppSettings {
  const AppSettings({this.serverUrl = '', this.apiKey = '', this.albumPrompt = AlbumPrompt.ask});

  final String serverUrl;
  final String apiKey;
  final AlbumPrompt albumPrompt;

  bool get isServerConfigured => serverUrl.isNotEmpty && apiKey.isNotEmpty;

  AppSettings copyWith({String? serverUrl, String? apiKey, AlbumPrompt? albumPrompt}) =>
      AppSettings(
        serverUrl: serverUrl ?? this.serverUrl,
        apiKey: apiKey ?? this.apiKey,
        albumPrompt: albumPrompt ?? this.albumPrompt,
      );
}

/// Persists the settings: the API key in the secure storage (Keychain on
/// iOS), the rest in shared preferences.
class SettingsStore {
  static const _serverUrlKey = 'server_url';
  static const _albumPromptKey = 'album_prompt';
  static const _apiKeyKey = 'api_key';

  final _secure = const FlutterSecureStorage();

  Future<AppSettings> load() async {
    final prefs = await SharedPreferences.getInstance();
    String? apiKey;
    try {
      apiKey = await _secure.read(key: _apiKeyKey);
    } catch (e) {
      debugPrint('Secure storage not readable: $e');
    }
    return AppSettings(
      serverUrl: prefs.getString(_serverUrlKey) ?? '',
      apiKey: apiKey ?? '',
      albumPrompt: AlbumPrompt.parse(prefs.getString(_albumPromptKey)),
    );
  }

  Future<void> save(AppSettings s) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_serverUrlKey, s.serverUrl);
    await prefs.setString(_albumPromptKey, s.albumPrompt.name);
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
      update(state.copyWith(serverUrl: HttpLpApi.normalizeBaseUrl(url), apiKey: apiKey.trim()));

  Future<void> setAlbumPrompt(AlbumPrompt prompt) => update(state.copyWith(albumPrompt: prompt));
}

/// The server API for the current settings.
final apiProvider = Provider<LpApi>((ref) {
  // Only the connection fields: changing other settings must not close the
  // HTTP client of a running download.
  final (url, key) = ref.watch(settingsProvider.select((s) => (s.serverUrl, s.apiKey)));
  if (url.isEmpty || key.isEmpty) return const UnconfiguredApi();
  final client = http.Client();
  ref.onDispose(client.close);
  return HttpLpApi(baseUrl: url, apiKey: key, client: client);
});
