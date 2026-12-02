import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../data/db/database.dart';
import '../../data/remote/lp_api.dart';
import '../../data/repositories/songs_repository.dart';

const _checkedPrefix = 'artist_credits_checked_v3.';
var _refreshing = false;

/// Adds catalog featuring credits to older downloaded songs in the background.
/// It never changes tracks the user has edited and records successful lookups
/// locally so the library is not queried on every launch.
Future<void> refreshArtistCredits({
  required LpApi api,
  required SongsRepository repository,
  required List<Song> songs,
}) async {
  if (_refreshing) return;
  _refreshing = true;
  try {
    final prefs = await SharedPreferences.getInstance();
    final pending = [
      for (final song in songs)
        if (song.youtubeId case final id?)
          if (prefs.getBool('$_checkedPrefix$id') != true) song,
    ];

    for (var start = 0; start < pending.length; start += 3) {
      final batch = pending.skip(start).take(3);
      await Future.wait(
        batch.map((song) async {
          final id = song.youtubeId!;
          try {
            final metadata = await api.metadata(id);
            if (!metadata.creditsResolved) return;
            final mainArtist = metadata.mainArtist?.trim();
            if (metadata.albumArtist case final albumArtist? when albumArtist.trim().isNotEmpty) {
              await repository.setCatalogAlbumArtistIfMissing(song.id, albumArtist.trim());
            }
            if (metadata.matched &&
                mainArtist != null &&
                mainArtist.isNotEmpty &&
                song.artist.trim() == mainArtist &&
                metadata.artist.trim().isNotEmpty &&
                metadata.artist.trim() != song.artist.trim()) {
              await repository.setCatalogArtistIfUnedited(song.id, song.artist, metadata.artist);
            }
            await prefs.setBool('$_checkedPrefix$id', true);
          } catch (error) {
            debugPrint('Artist credits refresh failed for ${song.title}: $error');
          }
        }),
      );
    }
  } finally {
    _refreshing = false;
  }
}
