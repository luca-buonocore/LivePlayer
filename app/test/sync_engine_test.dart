import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liveplayer/core/app_paths.dart';
import 'package:liveplayer/data/db/database.dart';
import 'package:liveplayer/data/remote/lp_api.dart';
import 'package:liveplayer/features/downloads/download_manager.dart';
import 'package:liveplayer/features/search/search_history.dart';
import 'package:liveplayer/features/settings/settings.dart';
import 'package:liveplayer/features/sync/sync_engine.dart';
import 'package:liveplayer/providers.dart';

import 'fake_api.dart';

/// One phone, PC, ... signed in to the same account, with its own storage.
class Device {
  Device(this.name, FakeSyncServer server, {this.autoDownload = AutoDownload.always}) {
    api.syncServer = server;
  }

  final String name;
  final AutoDownload autoDownload;
  final api = FakeLpApi();
  late final Directory root;
  late final AppDatabase db;
  late final ProviderContainer container;
  bool onWifi = true;

  Future<void> open() async {
    root = await Directory.systemTemp.createTemp('lp_sync_$name');
    await Directory('${root.path}/songs').create();
    await Directory('${root.path}/covers').create();
    db = AppDatabase(NativeDatabase.memory());
    container = ProviderContainer(
      overrides: [
        appPathsProvider.overrideWithValue(AppPaths(root)),
        databaseProvider.overrideWithValue(db),
        apiProvider.overrideWithValue(api),
        initialSettingsProvider.overrideWithValue(
          AppSettings(
            serverUrl: 'http://server',
            apiKey: 'key',
            accountName: 'Luca',
            autoDownload: autoDownload,
            deviceId: 'device-$name',
          ),
        ),
        syncRemoveFromQueueProvider.overrideWithValue((_) async {}),
        unmeteredNetworkProvider.overrideWithValue(() async => onWifi),
      ],
    );
  }

  Future<void> close() async {
    container.dispose();
    await db.close();
    await root.delete(recursive: true);
  }

  SyncEngine get engine => container.read(syncEngineProvider.notifier);
  SyncStatus get status => container.read(syncEngineProvider);

  /// Syncs and waits for the downloads it started.
  Future<void> sync() async {
    await engine.syncNow();
    for (var i = 0; i < 400; i++) {
      if (!container.read(downloadManagerProvider).any((j) => j.isActive)) break;
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
  }

  Future<List<Song>> songs() => container.read(songsRepositoryProvider).getAll();

  Future<Song> addSong(String id, {String? title}) async {
    await File('${root.path}/songs/$id.m4a').writeAsBytes([1]);
    return container
        .read(songsRepositoryProvider)
        .insert(
          SongsCompanion.insert(
            youtubeId: Value(id),
            title: title ?? 'Brano $id',
            artist: 'Lazza',
            filePath: 'songs/$id.m4a',
            album: const Value('SIRIO'),
            albumId: const Value('500'),
          ),
        );
  }

  Future<Song> addSongAs(
    String id, {
    required String title,
    required String artist,
    bool creditsResolved = false,
  }) async {
    await File('${root.path}/songs/$id.m4a').writeAsBytes([1]);
    return container
        .read(songsRepositoryProvider)
        .insert(
          SongsCompanion.insert(
            youtubeId: Value(id),
            title: title,
            artist: artist,
            filePath: 'songs/$id.m4a',
            album: const Value('Rockstar'),
            albumId: const Value('1'),
            creditsResolved: Value(creditsResolved),
          ),
        );
  }

  Future<List<String>> playlistSongs(String name) async {
    final repo = container.read(playlistsRepositoryProvider);
    final playlist = (await repo.getAll()).singleWhere((p) => p.name == name);
    return [for (final e in await repo.getEntries(playlist.id)) e.song.youtubeId!];
  }

  Future<String?> playlistCover(String name) async {
    final repo = container.read(playlistsRepositoryProvider);
    return (await repo.getAll()).singleWhere((p) => p.name == name).coverPath;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late FakeSyncServer server;
  late Device phone;
  late Device pc;

  setUp(() async {
    server = FakeSyncServer();
    phone = Device('phone', server);
    pc = Device('pc', server);
    await phone.open();
    await pc.open();
  });

  tearDown(() async {
    await phone.close();
    await pc.close();
  });

  test('songs and playlists added on one device are downloaded on the other', () async {
    final a = await phone.addSong('aaaaaaaaaaa');
    final b = await phone.addSong('bbbbbbbbbbb');
    final playlists = phone.container.read(playlistsRepositoryProvider);
    final mix = await playlists.create('Mix');
    await playlists.addSongs(mix, [b.id, a.id]);
    await phone.sync();

    await pc.sync();
    expect({for (final s in await pc.songs()) s.youtubeId}, {'aaaaaaaaaaa', 'bbbbbbbbbbb'});
    expect(pc.api.downloadCalls.toSet(), {'aaaaaaaaaaa', 'bbbbbbbbbbb'});
    // The playlist is complete once its songs have arrived.
    await pc.sync();
    expect(await pc.playlistSongs('Mix'), ['bbbbbbbbbbb', 'aaaaaaaaaaa']);
    expect(pc.status.devices, hasLength(2));
    expect(pc.status.missing, 0);
  });

  test('a deletion reaches the other device, also inside playlists', () async {
    await phone.addSong('aaaaaaaaaaa');
    await phone.addSong('bbbbbbbbbbb');
    await phone.sync();
    await pc.sync();
    await pc.sync();

    final song = (await pc.songs()).firstWhere((s) => s.youtubeId == 'aaaaaaaaaaa');
    // Deletions are compared to the second.
    await Future<void>.delayed(const Duration(milliseconds: 1100));
    await pc.container.read(libraryServiceProvider).deleteSong(song);
    await pc.sync();

    await phone.sync();
    expect([for (final s in await phone.songs()) s.youtubeId], ['bbbbbbbbbbb']);
    // And it is not downloaded again anywhere.
    await pc.sync();
    expect([for (final s in await pc.songs()) s.youtubeId], ['bbbbbbbbbbb']);
  });

  test('edits and search history travel too', () async {
    final a = await phone.addSong('aaaaaaaaaaa');
    await phone.sync();
    await pc.sync();

    await Future<void>.delayed(const Duration(milliseconds: 1100));
    await phone.container
        .read(songsRepositoryProvider)
        .updateInfo(a.id, title: 'Cenere', artist: 'Lazza', album: 'SIRIO');
    phone.container.read(searchHistoryProvider.notifier).add('sfera ebbasta');
    await phone.sync();
    await pc.sync();

    expect((await pc.songs()).single.title, 'Cenere');
    expect(pc.container.read(searchHistoryProvider), ['sfera ebbasta']);
  });

  test('likes travel, also with a song downloaded after the like', () async {
    final a = await phone.addSong('aaaaaaaaaaa');
    await phone.sync();
    await pc.sync();

    // Liked on the phone: the PC already has the song.
    await Future<void>.delayed(const Duration(milliseconds: 1100));
    final b = await phone.addSong('bbbbbbbbbbb');
    final repo = phone.container.read(songsRepositoryProvider);
    await repo.setLiked(a.id, true);
    await repo.setLiked(b.id, true);
    await phone.sync();
    await pc.sync(); // a gets the like, b is downloaded
    await pc.sync(); // b, now here, takes the like too
    expect(
      {for (final s in await pc.songs()) s.youtubeId: s.likedAt != null},
      {'aaaaaaaaaaa': true, 'bbbbbbbbbbb': true},
    );

    // And removed on the PC, it goes back to the phone.
    await Future<void>.delayed(const Duration(milliseconds: 1100));
    final onPc = (await pc.songs()).firstWhere((s) => s.youtubeId == 'aaaaaaaaaaa');
    await pc.container.read(songsRepositoryProvider).setLiked(onPc.id, false);
    await pc.sync();
    await phone.sync();
    expect(
      {for (final s in await phone.songs()) s.youtubeId: s.likedAt != null},
      {'aaaaaaaaaaa': false, 'bbbbbbbbbbb': true},
    );
  });

  test('on mobile data with "only Wi-Fi" nothing is downloaded by itself', () async {
    final tablet = Device('tablet', server, autoDownload: AutoDownload.wifi);
    await tablet.open();
    addTearDown(tablet.close);
    tablet.onWifi = false;

    await phone.addSong('aaaaaaaaaaa');
    await phone.sync();
    await tablet.sync();
    expect(await tablet.songs(), isEmpty);
    expect(tablet.status.missing, 1);

    // "Scarica ora".
    expect(await tablet.engine.downloadMissing(), 1);
    await tablet.sync();
    expect([for (final s in await tablet.songs()) s.youtubeId], ['aaaaaaaaaaa']);
  });

  test('a local playlist edit keeps the songs still downloading elsewhere', () async {
    final a = await phone.addSong('aaaaaaaaaaa');
    final b = await phone.addSong('bbbbbbbbbbb');
    final repo = phone.container.read(playlistsRepositoryProvider);
    final mix = await repo.create('Mix');
    await repo.addSongs(mix, [a.id, b.id]);
    await phone.sync();

    // The PC gets the playlist while b is not downloaded yet.
    pc.api.failingVideos.add('bbbbbbbbbbb');
    await pc.sync();
    await pc.sync();
    expect(await pc.playlistSongs('Mix'), ['aaaaaaaaaaa']);

    // Renaming it on the PC must not drop b for everyone.
    await Future<void>.delayed(const Duration(milliseconds: 1100));
    final pcRepo = pc.container.read(playlistsRepositoryProvider);
    final pcMix = (await pcRepo.getAll()).single;
    await pcRepo.rename(pcMix.id, 'Mix 2');
    await pc.sync();
    await phone.sync();
    expect(await phone.playlistSongs('Mix 2'), ['aaaaaaaaaaa', 'bbbbbbbbbbb']);
  });

  test('a playlist picture the server refuses does not stop the rest of the sync', () async {
    final a = await phone.addSong('aaaaaaaaaaa');
    final playlists = phone.container.read(playlistsRepositoryProvider);
    final mix = await playlists.create('Mix');
    await playlists.addSongs(mix, [a.id]);
    await File('${phone.root.path}/covers/pic.jpg').writeAsBytes([1, 2, 3]);
    await playlists.setCover(mix, 'covers/pic.jpg');
    phone.api.coversFail = true; // too large, or an old server

    await phone.sync();
    expect(phone.status.error, isNull);
    // The song and the playlist still reach the other device.
    await pc.sync();
    await pc.sync();
    expect(await pc.playlistSongs('Mix'), ['aaaaaaaaaaa']);
    expect(await pc.playlistCover('Mix'), isNull);
    // And the phone keeps the picture it chose.
    expect(await phone.playlistCover('Mix'), 'covers/pic.jpg');
    // The playlist is not written again at every sync (that would keep the
    // devices syncing in circles).
    final unchanged = (await playlists.getAll()).single.updatedAt;
    await phone.sync();
    await pc.sync();
    expect((await playlists.getAll()).single.updatedAt, unchanged);

    // Once the server takes it, it reaches the other device by itself,
    // without the playlist having to change again (at the next sync: the
    // playlist travels with the time the picture arrived).
    await Future<void>.delayed(const Duration(milliseconds: 1100));
    phone.api.coversFail = false;
    await phone.sync();
    await pc.sync();
    expect(await pc.playlistCover('Mix'), isNotNull);
  });

  test('resolved credits travel, so a song is never downloaded twice', () async {
    final a = await phone.addSong('aaaaaaaaaaa');
    await phone.sync();
    await pc.sync();
    expect((await pc.songs()).single.creditsResolved, isFalse);

    // The catalog gives the phone the full credits of the track.
    await Future<void>.delayed(const Duration(milliseconds: 1100));
    await phone.container.read(songsRepositoryProvider).setCreditsResolved(a.id);
    await phone.sync();
    await pc.sync();
    expect((await pc.songs()).single.creditsResolved, isTrue);
  });

  test('the same song from another upload is not downloaded again', () async {
    // The phone downloaded it before the catalog knew the guests, the PC
    // after: the same recording under two uploads, not two songs.
    await phone.addSongAs('aaaaaaaaaaa', title: 'Bancomat', artist: 'Sfera Ebbasta');
    await pc.addSongAs(
      'zzzzzzzzzzz',
      title: 'Bancomat',
      artist: 'Sfera Ebbasta, Tinie Tempah',
      creditsResolved: true,
    );
    await phone.sync();
    await pc.sync();
    await phone.sync();

    expect(pc.api.downloadCalls, isEmpty);
    expect(phone.api.downloadCalls, isEmpty);
    expect(await pc.songs(), hasLength(1));
    expect(await phone.songs(), hasLength(1));
    expect(pc.status.missing, 0);
  });

  test('server unreachable: a clear error, nothing lost', () async {
    phone.api.syncFails = true;
    await phone.addSong('aaaaaaaaaaa');
    await phone.sync();
    expect(phone.status.error, contains('non raggiungibile'));

    phone.api.syncFails = false;
    await phone.sync();
    expect(phone.status.error, isNull);
    expect(server.songs.keys, ['aaaaaaaaaaa']);
  });

  Future<void> onAlbum(Device d, Song song, String album, String albumId, int seconds) =>
      (d.db.update(d.db.songs)..where((t) => t.id.equals(song.id))).write(
        SongsCompanion(
          album: Value(album),
          albumId: Value(albumId),
          durationMs: Value(seconds * 1000),
        ),
      );

  test('the same title on another album, in a playlist, is downloaded', () async {
    // The PC has "Intro" of the second album in a playlist; the phone has
    // "Intro" of the first one, another song.
    final second = await pc.addSong('bbbbbbbbbbb', title: 'Intro');
    await onAlbum(pc, second, 'Secondo', '2', 95);
    final playlists = pc.container.read(playlistsRepositoryProvider);
    await playlists.addSongs(await playlists.create('Mix'), [second.id]);
    final first = await phone.addSong('aaaaaaaaaaa', title: 'Intro');
    await onAlbum(phone, first, 'Primo', '1', 60);

    await pc.sync();
    await phone.sync();
    expect(phone.api.downloadCalls, ['bbbbbbbbbbb']);
    await phone.sync();
    expect(await phone.playlistSongs('Mix'), ['bbbbbbbbbbb']);
  });

  test('a song deleted here is not downloaded again from the upload of another device', () async {
    // The same song, from two uploads.
    await pc.addSong('xxxxxxxxxxx', title: 'Cenere');
    await phone.addSong('yyyyyyyyyyy', title: 'Cenere');
    await pc.sync();
    await phone.sync();
    await pc.sync();
    expect(pc.api.downloadCalls, isEmpty);

    // Deletions are compared to the second.
    await Future<void>.delayed(const Duration(milliseconds: 1100));
    final song = (await pc.songs()).single;
    await pc.container.read(libraryServiceProvider).deleteSong(song);
    await pc.sync();
    await phone.sync();
    await pc.sync();

    expect(pc.api.downloadCalls, isEmpty);
    expect(await pc.songs(), isEmpty);
    expect(await phone.songs(), isEmpty); // deleted everywhere, like any song
    expect(server.songs.values.every((s) => s['deleted'] == true), isTrue);
  });

  test('deleting one "Intro" does not delete another "Intro"', () async {
    final second = await pc.addSong('bbbbbbbbbbb', title: 'Intro');
    await onAlbum(pc, second, 'Secondo', '2', 95);
    final first = await pc.addSong('aaaaaaaaaaa', title: 'Intro');
    await onAlbum(pc, first, 'Primo', '1', 60);
    await pc.sync();
    await phone.sync();
    expect(await phone.songs(), hasLength(2));

    await Future<void>.delayed(const Duration(milliseconds: 1100));
    await phone.container
        .read(libraryServiceProvider)
        .deleteSong((await phone.songs()).singleWhere((s) => s.youtubeId == 'aaaaaaaaaaa'));
    await phone.sync();
    await pc.sync();
    expect([for (final s in await pc.songs()) s.youtubeId], ['bbbbbbbbbbb']);
    expect([for (final s in await phone.songs()) s.youtubeId], ['bbbbbbbbbbb']);
  });

  test('the missing songs and "Scarica ora" agree', () async {
    await pc.addSong('aaaaaaaaaaa');
    await pc.addSong('bbbbbbbbbbb');
    await pc.sync();
    final phoneNever = Device('phone2', server, autoDownload: AutoDownload.never);
    await phoneNever.open();
    addTearDown(phoneNever.close);
    phoneNever.api.failures['bbbbbbbbbbb'] = ApiErrorKind.notFound; // gone from YouTube

    await phoneNever.sync();
    MissingSongs missing() => MissingSongs.of(
      phoneNever.status.missingIds,
      phoneNever.container.read(downloadManagerProvider),
    );
    expect(missing().toDownload, {'aaaaaaaaaaa', 'bbbbbbbbbbb'});

    expect(await phoneNever.engine.downloadMissing(), 2);
    await phoneNever.sync();
    expect(missing().toDownload, isEmpty);
    expect(missing().unavailable, {'bbbbbbbbbbb'});
    // Nothing left that "Scarica ora" could download, and it says so.
    expect(await phoneNever.engine.downloadMissing(), 0);
  });

  test('a sync between two big libraries does not stop the app for long', () async {
    Future<void> fill(Device d, String prefix) => d.db.batch((b) {
      for (var i = 0; i < 1500; i++) {
        final id = '$prefix${'$i'.padLeft(10, '0')}';
        b.insert(
          d.db.songs,
          SongsCompanion.insert(
            youtubeId: Value(id),
            title: '$prefix canzone $i',
            artist: '$prefix artista $i',
            filePath: 'songs/$id.m4a',
          ),
        );
      }
    });
    await fill(pc, 'P');
    await fill(phone, 'Q');
    await pc.sync();
    phone.api.serverDown = true; // only the sync itself is timed
    final watch = Stopwatch()..start();
    await phone.engine.syncNow();
    // It took about 49 seconds, comparing every song with every other.
    expect(watch.elapsed, lessThan(const Duration(seconds: 5)));
    expect(phone.status.missing, 1500);
  });
}
