import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Something played as a whole: an album of the library or a playlist.
@immutable
class RecentPlay {
  const RecentPlay.album(String this.albumKey) : playlistId = null;
  const RecentPlay.playlist(int this.playlistId) : albumKey = null;

  /// Library album ([albumKey] from library_logic), or null.
  final String? albumKey;

  /// Playlist id, or null.
  final int? playlistId;

  String encode() => albumKey != null ? 'album|$albumKey' : 'playlist|$playlistId';

  static RecentPlay? decode(String text) {
    final cut = text.indexOf('|');
    if (cut < 0) return null;
    final value = text.substring(cut + 1);
    return switch (text.substring(0, cut)) {
      'album' when value.isNotEmpty => RecentPlay.album(value),
      'playlist' => switch (int.tryParse(value)) {
        final id? => RecentPlay.playlist(id),
        null => null,
      },
      _ => null,
    };
  }

  @override
  bool operator ==(Object other) =>
      other is RecentPlay && other.albumKey == albumKey && other.playlistId == playlistId;

  @override
  int get hashCode => Object.hash(albumKey, playlistId);
}

/// Newest first, each once, at most [max].
List<RecentPlay> addRecentPlay(List<RecentPlay> list, RecentPlay play, {int max = 12}) =>
    [play, ...list.where((p) => p != play)].take(max).toList();

final recentPlaysProvider = NotifierProvider<RecentPlays, List<RecentPlay>>(RecentPlays.new);

/// Albums and playlists played lately, saved on the device (Home shows the
/// last ones; more are kept in case some get deleted).
class RecentPlays extends Notifier<List<RecentPlay>> {
  static const _key = 'home.recentPlays';

  @override
  List<RecentPlay> build() {
    _load();
    return const [];
  }

  Future<SharedPreferences?> _prefs() async {
    try {
      return await SharedPreferences.getInstance();
    } catch (e) {
      debugPrint('Recent plays not available: $e'); // e.g. tests
      return null;
    }
  }

  Future<void> _load() async {
    final saved = (await _prefs())?.getStringList(_key);
    if (saved == null || !ref.mounted || state.isNotEmpty) return;
    state = [for (final s in saved) ?RecentPlay.decode(s)];
  }

  void album(String albumKey) => _played(RecentPlay.album(albumKey));

  void playlist(int id) => _played(RecentPlay.playlist(id));

  Future<void> _played(RecentPlay play) async {
    state = addRecentPlay(state, play);
    await (await _prefs())?.setStringList(_key, [for (final p in state) p.encode()]);
  }
}
