import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/app_paths.dart';
import '../../data/db/database.dart';
import '../../data/remote/lp_api.dart';
import '../../data/repositories/songs_repository.dart';
import '../search/search_logic.dart';
import 'library_logic.dart';

const _checkedPrefix = 'artist_credits_checked_v4.';
var _refreshing = false;

/// Adds catalog featuring credits to older downloaded songs in the background.
/// It never changes tracks the user has edited and records successful lookups
/// locally so the library is not queried on every launch.
Future<void> refreshArtistCredits({
  required LpApi api,
  required AppPaths paths,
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
          if (prefs.getBool('$_checkedPrefix$id') != true || _needsCoverRepair(song)) song,
    ];

    for (var start = 0; start < pending.length; start += 3) {
      final batch = pending.skip(start).take(3);
      await Future.wait(
        batch.map((song) async {
          final id = song.youtubeId!;
          try {
            final metadata = await api.metadata(id);
            final metadataArtwork =
                metadata.albumId == song.albumId &&
                    normalizeForSearch(metadata.album ?? '') == normalizeForSearch(song.album ?? '')
                ? metadata.artworkUrl
                : null;
            await _repairCovers(api, paths, repository, song, metadataArtwork);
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

bool _isLegacyCover(String? path, String albumId) =>
    path != null && path.startsWith('covers/album_$albumId.');

bool _needsCoverRepair(Song song) {
  if (song.albumId != null &&
      song.album != null &&
      (song.coverPath == null || _isLegacyCover(song.coverPath, song.albumId!))) {
    return true;
  }
  return otherAlbumsOf(song).any(
    (link) =>
        link.albumId != null &&
        link.artworkUrl != null &&
        (link.coverPath == null || _isLegacyCover(link.coverPath, link.albumId!)),
  );
}

Future<void> _repairCovers(
  LpApi api,
  AppPaths paths,
  SongsRepository repository,
  Song song,
  String? metadataArtwork,
) async {
  final songAlbumId = song.albumId;
  final songAlbum = song.album;
  if (songAlbumId != null &&
      songAlbum != null &&
      (song.coverPath == null || _isLegacyCover(song.coverPath, songAlbumId))) {
    final artwork = song.artworkUrl ?? metadataArtwork;
    final path = await _saveEditionCover(api, paths, songAlbumId, songAlbum, artwork);
    if (path != null && path != song.coverPath) await repository.setCatalogCover(song.id, path);
  }

  final links = otherAlbumsOf(song);
  var changed = false;
  final repaired = <AlbumLink>[];
  for (final link in links) {
    if (link.albumId != null &&
        link.artworkUrl != null &&
        (link.coverPath == null || _isLegacyCover(link.coverPath, link.albumId!))) {
      final path = await _saveEditionCover(api, paths, link.albumId!, link.album, link.artworkUrl);
      if (path != null) {
        repaired.add(link.withCover(path));
        changed = true;
        continue;
      }
    }
    repaired.add(link);
  }
  if (changed) await repository.setOtherAlbums(song.id, encodeAlbumLinks(repaired));
}

Future<String?> _saveEditionCover(
  LpApi api,
  AppPaths paths,
  String albumId,
  String album,
  String? url,
) async {
  if (url == null || url.isEmpty) return null;
  final ext = switch (Uri.tryParse(url)?.path.split('.').last.toLowerCase()) {
    'png' => 'png',
    'webp' => 'webp',
    _ => 'jpg',
  };
  final relative = AppPaths.relative(AppPaths.coversDir, '${albumCoverStem(albumId, album)}.$ext');
  final file = File(paths.absolute(relative));
  try {
    if (!await file.exists() || await file.length() == 0) await api.downloadImage(url, file);
    return relative;
  } catch (error) {
    debugPrint('Album cover repair failed for $album: $error');
    return null;
  }
}
