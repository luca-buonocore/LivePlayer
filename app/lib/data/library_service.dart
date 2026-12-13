import 'dart:async';
import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../core/app_paths.dart';
import '../core/strings.dart';
import '../features/library/library_logic.dart';
import '../features/player/audio_engine.dart';
import 'db/database.dart';
import 'repositories/songs_repository.dart';

/// File-level operations on the library: importing local audio files and
/// deleting songs together with their files.
class LibraryService {
  LibraryService(this._paths, this._songs);
  final AppPaths _paths;
  final SongsRepository _songs;

  /// Copies [sourcePath] into the app storage and adds it to the library.
  Future<Song> importFile(String sourcePath, {String? displayName}) async {
    final ext = p.extension(sourcePath).toLowerCase();
    final fileName = 'local_${DateTime.now().microsecondsSinceEpoch}$ext';
    final relative = AppPaths.relative(AppPaths.songsDir, fileName);
    final target = File(_paths.absolute(relative));
    await File(sourcePath).copy(target.path);

    final name = p.basenameWithoutExtension(displayName ?? sourcePath);
    final (title, artist) = _splitArtistTitle(name);
    final duration = await _probeDuration(target.path);

    try {
      return await _songs.insert(
        SongsCompanion.insert(
          title: title,
          artist: artist,
          durationMs: Value(duration?.inMilliseconds),
          filePath: relative,
          sourceTitle: Value(name),
        ),
      );
    } catch (_) {
      await _deleteQuietly(target.path);
      rethrow;
    }
  }

  /// Deletes the song record (and its playlist entries) and its files.
  /// [deletedAt]: time of a deletion made on another device (sync).
  Future<void> deleteSong(Song song, {DateTime? deletedAt}) async {
    final cover = song.coverPath;
    final coverShared = cover != null && await _songs.isCoverShared(cover, exceptSongId: song.id);
    await _songs.delete(song.id, deletedAt: deletedAt);
    if (!await _songs.isFileUsed(song.filePath)) {
      await _deleteQuietly(_paths.absolute(song.filePath));
    }
    if (cover != null && !coverShared) await _deleteQuietly(_paths.absolute(cover));
  }

  /// Removes one album membership. A song shared with another edition is
  /// retained and promoted to that edition instead of being deleted.
  Future<List<Song>> deleteAlbum(
    AlbumGroup album, {
    Future<void> Function(Song song)? beforeDelete,
  }) async {
    final deleted = <Song>[];
    final seen = <int>{};
    final coversToClean = <String>{};

    if (album.isLoose) {
      for (final song in album.songs) {
        if (!seen.add(song.id)) continue;
        await beforeDelete?.call(song);
        await deleteSong(song);
        deleted.add(song);
      }
      return deleted;
    }

    for (final displayed in album.songs) {
      if (!seen.add(displayed.id)) continue;
      final song = await _songs.getById(displayed.id);
      if (song == null) continue;
      if (await _leaveAlbum(song, album.key, coversToClean, beforeDelete)) deleted.add(song);
    }

    for (final cover in coversToClean) {
      if (!await _songs.isCoverShared(cover, exceptSongId: -1)) {
        await _deleteQuietly(_paths.absolute(cover));
      }
    }
    return deleted;
  }

  /// Takes [song] off the album [albumKey] (its own album or one of its
  /// others). A song on no other album is deleted: true. Its covers that
  /// nothing uses any more are deleted too.
  Future<bool> removeFromAlbum(
    Song song,
    String albumKey, {
    Future<void> Function(Song song)? beforeDelete,
  }) async {
    final fresh = await _songs.getById(song.id);
    if (fresh == null) return false;
    final covers = <String>{};
    final deleted = await _leaveAlbum(fresh, albumKey, covers, beforeDelete);
    for (final cover in covers) {
      if (!await _songs.isCoverShared(cover, exceptSongId: -1)) {
        await _deleteQuietly(_paths.absolute(cover));
      }
    }
    return deleted;
  }

  /// [song] off the album [key]: promoted to another of its albums, or
  /// deleted when it has none (true). Covers to clean go in [coversToClean].
  Future<bool> _leaveAlbum(
    Song song,
    String key,
    Set<String> coversToClean,
    Future<void> Function(Song song)? beforeDelete,
  ) async {
    final links = otherAlbumsOf(song);
    final remaining = links.where((link) => albumKey(link.applyTo(song)) != key).toList();
    for (final link in links) {
      if (albumKey(link.applyTo(song)) == key && link.coverPath != null) {
        coversToClean.add(link.coverPath!);
      }
    }
    if (albumKey(song) == key) {
      if (song.coverPath != null) coversToClean.add(song.coverPath!);
      if (remaining.isEmpty) {
        await beforeDelete?.call(song);
        await deleteSong(song);
        return true;
      }
      final promoted = remaining.removeAt(0);
      await _songs.moveSongToAlbum(
        songId: song.id,
        album: promoted.album,
        albumId: promoted.albumId,
        albumArtist: promoted.albumArtist,
        trackNumber: promoted.trackNumber,
        year: promoted.year ?? song.year,
        artworkUrl: promoted.artworkUrl,
        coverPath: promoted.coverPath,
        otherAlbums: encodeAlbumLinks(remaining),
      );
    } else if (remaining.length != links.length) {
      await _songs.setOtherAlbums(song.id, encodeAlbumLinks(remaining));
    }
    return false;
  }

  /// Deletes several songs (e.g. loose songs).
  Future<void> deleteSongs(List<Song> songs) async {
    for (final song in songs) {
      await deleteSong(song);
    }
  }

  /// "Artist - Title.mp3" → ("Title", "Artist"); otherwise unknown artist.
  static (String, String) _splitArtistTitle(String name) {
    final parts = name.split(' - ');
    if (parts.length >= 2 && parts.first.trim().isNotEmpty) {
      return (parts.sublist(1).join(' - ').trim(), parts.first.trim());
    }
    return (name.trim(), LpStrings.unknownArtist);
  }

  /// The length of an audio file; null when it cannot be read (the player
  /// stores it the first time the song plays). Replaceable in tests.
  @visibleForTesting
  static Future<Duration?> Function(String path) probeDuration = MediaKitEngine.probeDuration;

  static Future<Duration?> _probeDuration(String path) => probeDuration(path);

  static Future<void> _deleteQuietly(String path) async {
    try {
      final file = File(path);
      if (await file.exists()) await file.delete();
    } catch (e) {
      debugPrint('Could not delete $path: $e');
    }
  }
}
