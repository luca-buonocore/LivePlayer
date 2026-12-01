import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/widgets.dart' show AppLifecycleListener;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart' show debugPrint;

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

/// Downloads again, from the server, the songs saved before the server
/// fixed YouTube's fragmented m4a files. Same file name, so the library,
/// playlists and queue are untouched.
class AudioRepair {
  AudioRepair({required this.api, required this.paths, this.skip});

  final LpApi api;
  final AppPaths paths;

  /// Songs not to touch now (the one playing); retried next time.
  final bool Function(Song song)? skip;

  /// Returns how many songs still need fixing (0 = all done).
  Future<int> run(List<Song> songs) async {
    var left = 0;
    for (final song in songs) {
      final videoId = song.youtubeId;
      if (videoId == null || !song.filePath.toLowerCase().endsWith('.m4a')) continue;
      final file = File(paths.absolute(song.filePath));
      if (!await file.exists() || !await isFragmentedMp4(file)) continue;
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
        if (e is ApiException && e.kind == ApiErrorKind.unreachable) return left;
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

/// Runs [AudioRepair] a few seconds after start and when the app comes back
/// to the foreground, until no song needs it.
final audioRepairProvider = Provider<void>((ref) {
  var running = false;
  var done = false;

  Future<void> run() async {
    if (running || done) return;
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
      ).run(songs);
      done = left == 0;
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
