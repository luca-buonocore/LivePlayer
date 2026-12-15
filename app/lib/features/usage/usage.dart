import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/db/database.dart' show Song;
import '../library/library_logic.dart';
import '../settings/settings.dart';

/// Where the usage statistics go (PostHog, see posthog_sink.dart).
abstract class UsageSink {
  void setEnabled(bool on);
  void capture(String event, Map<String, Object> properties);
}

/// Null: this build has no statistics (no key, tests), so nothing is asked.
final usageSinkProvider = Provider<UsageSink?>((ref) => null);

/// How the app is used, only if the user said yes: never titles, artists,
/// searches or the account.
final usageProvider = Provider<Usage>((ref) {
  final sink = ref.watch(usageSinkProvider);
  final on = ref.watch(settingsProvider.select((s) => s.usageStats ?? false));
  sink?.setEnabled(on);
  return Usage(on ? sink : null);
});

/// Which page an album was opened from.
enum AlbumFrom { library, home, search, artist, player }

/// What moved the song to another point.
enum SeekWith { disc, bar, lyrics }

class Usage {
  const Usage(this._sink);
  final UsageSink? _sink;

  void appOpened() => _log('app_opened');
  void searched() => _log('searched');
  void albumOpened(AlbumFrom from) => _log('album_opened', {'from': from.name});
  void sleeveTurned() => _log('sleeve_turned');
  void seeked(SeekWith how) => _log('seeked', {'with': how.name});
  void downloadFailed(String reason) => _log('download_failed', {'reason': reason});

  /// A song that counts as listened. [inRow]: how many of the same album in
  /// a row, with this one. [from]: 'album', 'playlist' or 'library'.
  Future<void> songPlayed({required int inRow, required String from, required bool shuffle}) async {
    if (_sink == null) return;
    _log('song_played', {
      'in_row': inRow,
      'from': from,
      'shuffle': shuffle,
      'offline': await _offline(),
    });
  }

  void _log(String event, [Map<String, Object> properties = const {}]) =>
      _sink?.capture(event, properties);

  static Future<bool> _offline() async {
    try {
      return (await Connectivity().checkConnectivity()).contains(ConnectivityResult.none);
    } catch (e) {
      debugPrint('Connection not known: $e');
      return false;
    }
  }
}

/// Counts the songs of the same album listened to one after the other.
class AlbumRun {
  String? _album;
  int _length = 0;

  int add(Song song) {
    final album = albumKey(song);
    _length = album != null && album == _album ? _length + 1 : 1;
    _album = album;
    return _length;
  }
}
