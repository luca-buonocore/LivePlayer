import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/widgets.dart' show AppLifecycleListener;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart' show debugPrint;
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/app_paths.dart';
import '../../data/db/database.dart';
import '../../data/remote/lp_api.dart';
import '../../providers.dart';
import '../player/player_controller.dart';
import '../settings/settings.dart';

/// True if [file] is a fragmented MP4/M4A, the way YouTube sends audio
/// (brand "dash", moof fragments). iOS gets the duration of these wrong
/// (twice as long, minutes of silence at the end); the server now turns
/// them into plain m4a files (server: audio_fix.py). Reads only box headers.
Future<bool> isFragmentedMp4(File file) async {
  RandomAccessFile? raf;
  try {
    raf = await file.open();
    final length = await raf.length();
    var offset = 0;
    for (var i = 0; i < 64 && offset + 8 <= length; i++) {
      await raf.setPosition(offset);
      final header = await raf.read(16);
      if (header.length < 8) return false;
      final data = ByteData.sublistView(header);
      var size = data.getUint32(0);
      final kind = String.fromCharCodes(header.sublist(4, 8));
      if (kind == 'ftyp' &&
          header.length >= 12 &&
          String.fromCharCodes(header.sublist(8, 12)) == 'dash') {
        return true;
      }
      if (kind == 'moof' || kind == 'sidx' || kind == 'mvex') return true;
      if (kind == 'moov' && await _hasChild(raf, offset, size, 'mvex')) return true;
      if (size == 1 && header.length >= 16) {
        size = data.getUint64(8);
      } else if (size == 0) {
        return false; // box runs to the end of the file
      }
      if (size < 8) return false;
      offset += size;
    }
    return false;
  } on Object {
    return false;
  } finally {
    await raf?.close();
  }
}

Future<bool> _hasChild(RandomAccessFile raf, int offset, int size, String wanted) async {
  var child = offset + 8;
  final end = offset + size;
  while (child + 8 <= end) {
    await raf.setPosition(child);
    final header = await raf.read(8);
    if (header.length < 8) return false;
    final childSize = ByteData.sublistView(header).getUint32(0);
    if (String.fromCharCodes(header.sublist(4, 8)) == wanted) return true;
    if (childSize < 8) return false;
    child += childSize;
  }
  return false;
}

/// Downloads again the audio of library songs whose file is gone (the song
/// still shows as downloaded, but there is nothing to play). Same file
/// name, so the library, playlists and queue are untouched. One download
/// per song at a time, whoever asks (the player, the check at start).
class MissingAudio {
  MissingAudio({required this.api, required this.paths});

  final LpApi Function() api;
  final AppPaths paths;
  final _running = <String, Future<bool>>{};

  Future<bool> isMissing(Song song) async => !await File(paths.absolute(song.filePath)).exists();

  /// True once [song]'s file is there again.
  Future<bool> restore(Song song) {
    final key = song.filePath;
    return _running[key] ??= _restore(song).whenComplete(() {
      _running.remove(key);
    });
  }

  Future<bool> _restore(Song song) async {
    final file = File(paths.absolute(song.filePath));
    if (await file.exists()) return true;
    final videoId = song.youtubeId;
    final api = this.api();
    if (videoId == null || api is UnconfiguredApi) return false;
    final part = File('${file.path}.restore');
    try {
      await api.downloadAudio(videoId, part);
      await part.rename(file.path);
      debugPrint('Missing audio: downloaded again ${song.title}');
      return true;
    } on Object catch (e) {
      await AudioRepair._delete(part);
      debugPrint('Missing audio: ${song.title} not downloaded again: $e');
      return false;
    }
  }
}

/// Null in tests: there files are not checked.
final missingAudioProvider = Provider<MissingAudio?>((ref) => null);

/// Downloads again, from the server, the songs saved before the server
/// fixed YouTube's fragmented m4a files. Same file name, so the library,
/// playlists and queue are untouched.
class AudioRepair {
  AudioRepair({required this.api, required this.paths, this.skip, this.missing});

  final LpApi api;
  final AppPaths paths;

  /// Fetches the files that are gone altogether.
  final MissingAudio? missing;

  /// Songs not to touch now (the one playing); retried next time.
  final bool Function(Song song)? skip;

  /// Returns how many songs still need fixing (0 = all done). With
  /// [onlyMissing] only the files that are gone are looked for.
  Future<int> run(List<Song> songs, {bool onlyMissing = false}) async {
    var left = 0;
    for (final song in songs) {
      final videoId = song.youtubeId;
      if (videoId == null) continue;
      final file = File(paths.absolute(song.filePath));
      if (!await file.exists()) {
        if (missing == null) continue;
        if (!await missing!.restore(song)) {
          left++;
        }
        continue;
      }
      if (onlyMissing || !song.filePath.toLowerCase().endsWith('.m4a')) continue;
      if (!await isFragmentedMp4(file)) continue;
      if (skip?.call(song) ?? false) {
        left++;
        continue;
      }
      final part = File('${file.path}.repair');
      try {
        final audio = await api.downloadAudio(videoId, part);
        if (audio.extension != 'm4a' || await isFragmentedMp4(part)) {
          // The server has not been updated yet: no point downloading the
          // others now.
          await _delete(part);
          debugPrint('Audio repair: the server still sends fragmented files');
          return left + 1;
        }
        await part.rename(file.path);
        debugPrint('Audio repair: fixed ${song.title}');
      } on Object catch (e) {
        await _delete(part);
        debugPrint('Audio repair of ${song.title} failed: $e');
        left++;
        if (e is ApiException &&
            (e.kind == ApiErrorKind.unreachable || e.kind == ApiErrorKind.rateLimited)) {
          return left;
        }
      }
    }
    return left;
  }

  static Future<void> _delete(File f) async {
    try {
      if (await f.exists()) await f.delete();
    } on Object catch (_) {}
  }
}

/// Downloads again the songs whose audio was the wrong version (the
/// "clean" one, with the words cut out): the server has the list of which
/// video to take instead. Same song and same file name, so playlists, likes
/// and listens are untouched. Each device does it once per replacement.
class AudioReplacer {
  AudioReplacer({required this.api, required this.paths, required this.prefs, this.skip});

  final LpApi api;
  final AppPaths paths;
  final SharedPreferences prefs;

  /// Not now: the song being played (its file is open).
  final bool Function(Song song)? skip;

  static const _prefix = 'audio_replaced_';

  Future<void> run(List<Song> songs) async {
    final Map<String, String> wanted;
    try {
      wanted = await api.audioReplacements();
    } on ApiException catch (e) {
      debugPrint('Audio replacements not known: $e'); // off, or an old server
      return;
    }
    for (final song in songs) {
      final id = song.youtubeId;
      final video = wanted[id];
      if (video == null || prefs.getString('$_prefix$id') == video) continue;
      if (skip?.call(song) ?? false) continue;
      final file = File(paths.absolute(song.filePath));
      final part = File('${file.path}.replace');
      try {
        final audio = await api.downloadAudio(video, part);
        if (!file.path.toLowerCase().endsWith('.${audio.extension}')) {
          throw StateError('another format: ${audio.extension}');
        }
        await part.rename(file.path);
        await prefs.setString('$_prefix$id', video);
        debugPrint('Audio replaced: ${song.title}');
      } on Object catch (e) {
        await AudioRepair._delete(part);
        debugPrint('Audio of ${song.title} not replaced: $e');
        if (e is ApiException &&
            (e.kind == ApiErrorKind.unreachable || e.kind == ApiErrorKind.rateLimited)) {
          return; // the others next time
        }
      }
    }
  }
}

/// Runs [AudioRepair] a few seconds after start and when the app comes back
/// to the foreground: the fragmented files until none is left, the missing
/// ones every time. Then [AudioReplacer].
final audioRepairProvider = Provider<void>((ref) {
  var running = false;
  var done = false;

  Future<void> run() async {
    if (running) return;
    final api = ref.read(apiProvider);
    if (api is UnconfiguredApi) return;
    final songs = await ref.read(songsRepositoryProvider).getAll();
    if (!ref.mounted) return;
    running = true;
    try {
      final current = ref.read(playerControllerProvider).current?.item.id;
      final left = await AudioRepair(
        api: api,
        paths: ref.read(appPathsProvider),
        skip: (s) => s.id == current,
        missing: ref.read(missingAudioProvider),
      ).run(songs, onlyMissing: done);
      done = done || left == 0;
      if (!ref.mounted) return;
      await AudioReplacer(
        api: api,
        paths: ref.read(appPathsProvider),
        prefs: await SharedPreferences.getInstance(),
        // Asked song by song: another one may be playing by then.
        skip: (s) => !ref.mounted || s.id == ref.read(playerControllerProvider).current?.item.id,
      ).run(songs);
    } finally {
      running = false;
    }
  }

  final start = Timer(const Duration(seconds: 8), () => unawaited(run()));
  final lifecycle = AppLifecycleListener(onResume: () => unawaited(run()));
  ref.onDispose(() {
    start.cancel();
    lifecycle.dispose();
  });
});
