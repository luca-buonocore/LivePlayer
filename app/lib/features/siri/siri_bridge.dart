import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/db/database.dart';
import '../../providers.dart';
import '../library/library_logic.dart';
import '../player/player_controller.dart';

/// The Siri commands ("Ehi Siri, riproduci i preferiti su LivePlayer"), iPhone
/// only. The commands themselves are App Intents in ios/Runner/AppDelegate.swift;
/// they reach this side on the `liveplayer/siri` channel. In the other
/// direction this keeps iOS told of the playlist and album names (so Siri knows
/// them) and of the song playing ("cosa sta suonando").
///
/// Watch [siriBridgeProvider] once, high in the tree, to start it.
final siriBridgeProvider = Provider<void>((ref) {
  if (kIsWeb || !Platform.isIOS) return;
  const channel = MethodChannel('liveplayer/siri');

  channel.setMethodCallHandler((call) async {
    if (call.method != 'play') return false;
    final args = Map<String, Object?>.from(call.arguments as Map? ?? const {});
    return runSiriCommand(ref, args['kind'] as String? ?? '', args['id'] as String?);
  });
  ref.onDispose(() => channel.setMethodCallHandler(null));

  Future<void> send(String method, Object? args) async {
    try {
      await channel.invokeMethod<void>(method, args);
    } on MissingPluginException {
      // Not on a real iPhone build (tests).
    } on PlatformException catch (e) {
      debugPrint('Siri: $method failed: $e');
    }
  }

  // The names Siri can match, sent again whenever they change.
  var lastCatalog = '';
  void pushCatalog() {
    final songs = ref.read(songsProvider).value ?? const <Song>[];
    final playlists = ref.read(playlistsProvider).value ?? const [];
    final catalog = jsonEncode({
      'playlists': [
        for (final p in playlists) {'id': '${p.playlist.id}', 'name': p.playlist.name},
      ],
      'albums': [
        for (final a in groupAlbums(songs))
          if (!a.isLoose && a.name.isNotEmpty) {'id': a.key, 'name': a.name, 'artist': a.artist},
      ],
    });
    if (catalog == lastCatalog) return;
    lastCatalog = catalog;
    unawaited(send('setCatalog', catalog));
  }

  ref.listen(songsProvider, (_, _) => pushCatalog(), fireImmediately: true);
  ref.listen(playlistsProvider, (_, _) => pushCatalog());

  ref.listen(playerControllerProvider.select((q) => q.current?.item), (_, song) {
    unawaited(
      send(
        'setNowPlaying',
        song == null ? null : jsonEncode({'title': song.title, 'artist': song.artist}),
      ),
    );
  }, fireImmediately: true);

  // Commands that arrived while the app was starting run now.
  unawaited(send('ready', null));
});

/// Runs one Siri command; false when there is nothing to play.
@visibleForTesting
Future<bool> runSiriCommand(Ref ref, String kind, String? id) async {
  final player = ref.read(playerControllerProvider.notifier);
  final songs = await ref.read(songsProvider.future);
  switch (kind) {
    case 'favorites':
      final liked = ref.read(likedSongsProvider);
      if (liked.isEmpty) return false;
      await player.playSongs(liked, shuffle: false);
      return true;
    case 'shuffle':
      if (songs.isEmpty) return false;
      await player.playSongs(
        songs,
        startIndex: DateTime.now().microsecond % songs.length,
        shuffle: true,
      );
      return true;
    case 'playlist':
      final playlistId = int.tryParse(id ?? '');
      if (playlistId == null) return false;
      final entries = await ref.read(playlistsRepositoryProvider).watchEntries(playlistId).first;
      if (entries.isEmpty) return false;
      await player.playSongs(
        [for (final e in entries) e.song],
        shuffle: false,
        playlistId: playlistId,
      );
      return true;
    case 'album':
      final album = groupAlbums(songs).where((a) => a.key == id).firstOrNull;
      if (album == null) return false;
      await player.playSongs(album.songs, shuffle: false);
      return true;
  }
  return false;
}
