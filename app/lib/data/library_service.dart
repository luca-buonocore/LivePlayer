import 'dart:async';
import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:flutter/foundation.dart';
import 'package:just_audio/just_audio.dart';
import 'package:path/path.dart' as p;

import '../core/app_paths.dart';
import '../core/strings.dart';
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
    await _deleteQuietly(_paths.absolute(song.filePath));
    if (cover != null && !coverShared) await _deleteQuietly(_paths.absolute(cover));
  }

  /// Deletes several songs (e.g. a whole album). Shared covers are removed
  /// with the last song that uses them.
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

  static Future<Duration?> _probeDuration(String path) async {
    final player = AudioPlayer();
    try {
      return await player.setFilePath(path, preload: true).timeout(const Duration(seconds: 10));
    } catch (e) {
      debugPrint('Could not read duration of $path: $e');
      return null;
    } finally {
      unawaited(player.dispose());
    }
  }

  static Future<void> _deleteQuietly(String path) async {
    try {
      final file = File(path);
      if (await file.exists()) await file.delete();
    } catch (e) {
      debugPrint('Could not delete $path: $e');
    }
  }
}
