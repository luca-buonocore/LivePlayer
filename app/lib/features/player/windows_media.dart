import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../providers.dart';
import 'player_controller.dart';

/// Windows' own media controls: the panel by the volume keys, the lock screen
/// after Win+L and the keyboard's media keys. Native side:
/// windows/runner/media_controls.cpp, on the `liveplayer/media` channel.
///
/// Watch [windowsMediaProvider] once, high in the tree, to start it.
final windowsMediaProvider = Provider<void>((ref) {
  if (kIsWeb || !Platform.isWindows) return;
  const channel = MethodChannel('liveplayer/media');

  channel.setMethodCallHandler((call) async {
    if (call.method != 'button') return;
    final player = ref.read(playerControllerProvider.notifier);
    switch (call.arguments) {
      case 'play':
        await player.resume();
      case 'pause':
        await player.pause();
      case 'next':
        await player.next();
      case 'previous':
        await player.previous();
    }
  });
  ref.onDispose(() => channel.setMethodCallHandler(null));

  int? shownSong;
  void push() {
    final queue = ref.read(playerControllerProvider);
    final song = queue.current?.item;
    if (song == null) {
      shownSong = null;
      unawaited(_send(channel, 'clear', null));
      return;
    }
    final changed = song.id != shownSong;
    shownSong = song.id;
    final cover = song.coverPath;
    unawaited(
      _send(channel, 'update', {
        'songChanged': changed,
        'title': song.title,
        'artist': song.artist,
        'album': song.album ?? '',
        'cover': cover == null ? '' : ref.read(appPathsProvider).absolute(cover),
        'playing': ref.read(playerStateProvider).value?.playing ?? false,
        'hasNext': queue.hasNext,
      }),
    );
  }

  ref.listen(playerControllerProvider, (_, _) => push(), fireImmediately: true);
  ref.listen(playerStateProvider.select((s) => s.value?.playing ?? false), (_, _) => push());
});

Future<void> _send(MethodChannel channel, String method, Object? args) async {
  try {
    await channel.invokeMethod<void>(method, args);
  } on MissingPluginException {
    // Tests, or a runner without the media controls.
  } on PlatformException catch (e) {
    debugPrint('Windows media controls: $method failed: $e');
  }
}
