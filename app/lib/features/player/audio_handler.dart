import 'dart:async';

import 'package:audio_service/audio_service.dart';
import 'package:just_audio/just_audio.dart';

/// What the system controls (lock screen, Control Center, notification,
/// headphones, car) can ask. Implemented by the player controller, which owns
/// the queue.
abstract interface class PlayerCommands {
  Future<void> resume();
  Future<void> pause();
  Future<void> next();
  Future<void> previous();
  Future<void> seek(Duration position);
}

/// Bridge between the app player and the operating system media session.
///
/// Mirrors the [AudioPlayer] state into [playbackState]; the controller
/// publishes the current song in [mediaItem]. Registered with
/// [AudioService.init] only on iOS/Android; elsewhere it is a plain object
/// nobody listens to.
class LpAudioHandler extends BaseAudioHandler with SeekHandler {
  LpAudioHandler(this._player) {
    _subscriptions = [
      _player.playbackEventStream.listen((_) => _broadcast(), onError: (Object _) {}),
      _player.playingStream.listen((_) => _broadcast()),
    ];
  }

  final AudioPlayer _player;
  late final List<StreamSubscription<Object?>> _subscriptions;

  /// Set by the controller; while null, commands go straight to the player.
  PlayerCommands? commands;

  void _broadcast() {
    final playing = _player.playing;
    playbackState.add(
      playbackState.value.copyWith(
        controls: [
          MediaControl.skipToPrevious,
          playing ? MediaControl.pause : MediaControl.play,
          MediaControl.skipToNext,
        ],
        systemActions: const {MediaAction.seek},
        androidCompactActionIndices: const [0, 1, 2],
        processingState: switch (_player.processingState) {
          ProcessingState.idle => AudioProcessingState.idle,
          ProcessingState.loading => AudioProcessingState.loading,
          ProcessingState.buffering => AudioProcessingState.buffering,
          ProcessingState.ready => AudioProcessingState.ready,
          ProcessingState.completed => AudioProcessingState.completed,
        },
        playing: playing,
        updatePosition: _player.position,
        bufferedPosition: _player.bufferedPosition,
        speed: _player.speed,
      ),
    );
  }

  @override
  Future<void> play() => commands?.resume() ?? _player.play();

  @override
  Future<void> pause() => commands?.pause() ?? _player.pause();

  @override
  Future<void> skipToNext() => commands?.next() ?? Future.value();

  @override
  Future<void> skipToPrevious() => commands?.previous() ?? Future.value();

  @override
  Future<void> seek(Duration position) => commands?.seek(position) ?? _player.seek(position);

  /// "Stop" from the system (e.g. the notification is swiped away): pause,
  /// keeping the queue, so the app can resume from the same point.
  @override
  Future<void> stop() async {
    await pause();
    await super.stop();
  }

  Future<void> dispose() async {
    for (final s in _subscriptions) {
      await s.cancel();
    }
  }
}
