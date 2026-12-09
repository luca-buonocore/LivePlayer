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

/// Albums whose artists were asked to the catalog (a joint album such as
/// "Her Loss" is by "Drake, 21 Savage"). v1: once per album.
const _albumCheckedPrefix = 'album_artist_checked_v1.';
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
          if (prefs.getBool('$_checkedPrefix$id') != true || _needsCoverRepair(paths, song)) song,
    ];

    await _refreshAlbumArtists(api, repository, prefs, songs);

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
            // The catalog knows every guest of this track: from now on a
            // track with another guest is another recording, not a second
            // copy of this one.
            await repository.setCreditsResolved(song.id);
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

/// Asks the catalog once who each album of the library is by, and puts it on
/// its songs: the album artist is the album's, never a track's guests.
Future<void> _refreshAlbumArtists(
  LpApi api,
  SongsRepository repository,
  SharedPreferences prefs,
  List<Song> songs,
) async {
  final albumIds = <String>{
    for (final song in songs)
      if (song.albumId case final id? when prefs.getBool('$_albumCheckedPrefix$id') != true) id,
  };
  for (final id in albumIds) {
    try {
      final artist = (await api.albumArtist(id))?.trim();
      if (artist != null && artist.isNotEmpty) await repository.setAlbumArtistOf(id, artist);
      await prefs.setBool('$_albumCheckedPrefix$id', true);
    } catch (error) {
      debugPrint('Album artist refresh failed for $id: $error');
      return; // server unreachable: try again on the next change
    }
  }
}

/// The cover is not this album's own file: the old one shared by every
/// edition, or the one of another album (e.g. the standard edition's on
/// the international one).
bool _isOtherCover(String? path, String albumId, String album) {
  if (path == null) return false;
  final name = path.split('/').last;
  final dot = name.lastIndexOf('.');
  return (dot < 0 ? name : name.substring(0, dot)) != albumCoverStem(albumId, album);
}

/// No cover file where the song says (deleted, or never fully downloaded).
bool _coverMissing(AppPaths paths, String? path) {
  if (path == null) return true;
  final file = File(paths.absolute(path));
  return !file.existsSync() || file.lengthSync() == 0;
}

bool _needsCoverRepair(AppPaths paths, Song song) {
  if (song.albumId != null &&
      song.album != null &&
      (_coverMissing(paths, song.coverPath) ||
          _isOtherCover(song.coverPath, song.albumId!, song.album!))) {
    return true;
  }
  return otherAlbumsOf(song).any(
    (link) =>
        link.albumId != null &&
        link.artworkUrl != null &&
        (link.coverPath == null || _isOtherCover(link.coverPath, link.albumId!, link.album)),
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
      (_coverMissing(paths, song.coverPath) ||
          _isOtherCover(song.coverPath, songAlbumId, songAlbum))) {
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
        (link.coverPath == null || _isOtherCover(link.coverPath, link.albumId!, link.album))) {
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
  // Already here (downloaded for another song of the album).
  for (final ext in const ['jpg', 'png', 'webp']) {
    final relative = AppPaths.relative(
      AppPaths.coversDir,
      '${albumCoverStem(albumId, album)}.$ext',
    );
    final file = File(paths.absolute(relative));
    if (await file.exists() && await file.length() > 0) return relative;
  }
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
