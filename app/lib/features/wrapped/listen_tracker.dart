import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../../data/db/database.dart';

/// Counts how long each song in the player is really listened to, and writes
/// it in the history for the yearly recap.
///
/// A listen counts after 30 seconds of play (or half the song, if shorter):
/// skipped songs do not count. Seeking does not add time; only playing does.
class ListenTracker {
  ListenTracker({required this.start, required this.update, DateTime Function()? clock})
    : _clock = clock ?? DateTime.now;

  /// Writes a new listen; returns its id.
  final Future<int> Function(Song song, DateTime at, int listenedMs) start;

  /// Updates how long a listen lasted.
  final Future<void> Function(int id, int listenedMs) update;
  final DateTime Function() _clock;

  static const _threshold = Duration(seconds: 30);

  /// While a listen goes on, its time is saved this often.
  static const _saveEvery = Duration(seconds: 15);

  int? _entry;
  Song? _song;
  DateTime? _startedAt;
  Duration _last = Duration.zero;
  int _listenedMs = 0;
  int _savedMs = 0;
  Future<int?>? _row;

  /// The listened time of the current song, so far.
  int get listenedMs => _listenedMs;

  /// The time needed for [song] to count as listened.
  static int thresholdMs(Song song) {
    final half = (song.durationMs ?? _threshold.inMilliseconds * 2) ~/ 2;
    return math.min(_threshold.inMilliseconds, half);
  }

  /// Every position update of the player. [entry] tells queue entries apart
  /// (the same song twice in a row is two listens).
  void onPosition({
    required int? entry,
    required Song? song,
    required Duration position,
    required bool playing,
  }) {
    if (entry == null || song == null) return;
    if (entry != _entry) {
      finish();
      _entry = entry;
      _song = song;
      _startedAt = _clock();
      _last = position;
      return;
    }
    final delta = position - _last;
    _last = position;
    // Only time that actually played: no seeks, no jumps back.
    if (!playing || delta <= Duration.zero || delta > const Duration(seconds: 2)) return;
    _listenedMs += delta.inMilliseconds;

    if (_row == null) {
      if (_listenedMs >= thresholdMs(song)) {
        _savedMs = _listenedMs;
        _row = start(song, _startedAt ?? _clock(), _listenedMs).then<int?>(
          (id) => id,
          onError: (Object e) {
            debugPrint('Listen not saved: $e');
            return null;
          },
        );
      }
    } else if (_listenedMs - _savedMs >= _saveEvery.inMilliseconds) {
      _save();
    }
  }

  /// The song is over, skipped or played again: its last time is saved and
  /// the next position starts a new listen.
  void finish() {
    if (_row != null && _listenedMs != _savedMs) _save();
    _entry = null;
    _song = null;
    _startedAt = null;
    _row = null;
    _listenedMs = 0;
    _savedMs = 0;
  }

  void _save() {
    final row = _row;
    if (row == null) return;
    final ms = _listenedMs;
    _savedMs = ms;
    unawaited(
      row
          .then((id) async {
            if (id != null) await update(id, ms);
          })
          .catchError((Object e) => debugPrint('Listen time not saved: $e')),
    );
  }

  /// For tests: the song being tracked.
  @visibleForTesting
  Song? get song => _song;
}
