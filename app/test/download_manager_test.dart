import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liveplayer/core/app_paths.dart';
import 'package:liveplayer/data/db/database.dart';
import 'package:liveplayer/data/remote/remote_models.dart';
import 'package:liveplayer/features/downloads/download_manager.dart';
import 'package:liveplayer/features/library/library_logic.dart';
import 'package:liveplayer/features/settings/settings.dart';
import 'package:liveplayer/providers.dart';

import 'fake_api.dart';

void main() {
  late Directory root;
  late AppDatabase db;
  late FakeLpApi api;
  late ProviderContainer container;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('lp_test');
    await Directory('${root.path}/songs').create();
    await Directory('${root.path}/covers').create();
    db = AppDatabase(NativeDatabase.memory());
    api = FakeLpApi();
    container = ProviderContainer(
      overrides: [
        appPathsProvider.overrideWithValue(AppPaths(root)),
        databaseProvider.overrideWithValue(db),
        apiProvider.overrideWithValue(api),
      ],
    );
  });

  tearDown(() async {
    container.dispose();
    await db.close();
    await root.delete(recursive: true);
  });

  DownloadManager manager() => container.read(downloadManagerProvider.notifier);
  List<DownloadJob> jobs() => container.read(downloadManagerProvider);

  Future<void> settle() async {
    for (var i = 0; i < 400 && jobs().any((j) => j.isActive); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
  }

  Future<List<Song>> songs() => db.select(db.songs).get();

  test('downloads, saves metadata and keeps the original title', () async {
    expect(await manager().enqueue(meta('aaaaaaaaaaa', track: 7)), isTrue);
    await settle();

    expect(jobs().single.status, DownloadStatus.done);
    final song = (await songs()).single;
    expect(song.youtubeId, 'aaaaaaaaaaa');
    expect(song.title, 'Brano aaaaaaaaaaa');
    expect(song.sourceTitle, 'Artista - Brano aaaaaaaaaaa (Official Audio)');
    expect(song.album, 'Disco');
    expect(song.trackNumber, 7);
    expect(song.year, 2026);
    expect(song.durationMs, 200000);
    expect(song.filePath, 'songs/yt_aaaaaaaaaaa.m4a');
    expect(song.coverPath, startsWith('covers/album_500_'));
    expect(File('${root.path}/songs/yt_aaaaaaaaaaa.m4a').lengthSync(), 1000);
    expect(File('${root.path}/songs/yt_aaaaaaaaaaa.part').existsSync(), isFalse);
  });

  test('songs of the same album share one cover file', () async {
    await manager().enqueueAll([meta('aaaaaaaaaaa'), meta('bbbbbbbbbbb', track: 2)]);
    await settle();
    final coverPaths = {for (final s in await songs()) s.coverPath};
    expect(coverPaths, hasLength(1));
    expect(coverPaths.single, startsWith('covers/album_500_'));
    expect(api.imageCalls, 1);
  });

  test('songs already in the library or in the queue are skipped', () async {
    await manager().enqueue(meta('aaaaaaaaaaa'));
    await settle();
    expect(await manager().enqueue(meta('aaaaaaaaaaa')), isFalse);
    final added = await manager().enqueueAll([
      meta('bbbbbbbbbbb'),
      meta('bbbbbbbbbbb'),
      meta('aaaaaaaaaaa'),
    ]);
    expect(added, 1);
    await settle();
    expect(api.downloadCalls, ['aaaaaaaaaaa', 'bbbbbbbbbbb']);
  });

  test('a failed download leaves no file and can be retried', () async {
    api.failingVideos.add('ccccccccccc');
    await manager().enqueueAll([meta('ccccccccccc'), meta('ddddddddddd')]);
    await settle();

    final failed = jobs().firstWhere((j) => j.videoId == 'ccccccccccc');
    expect(failed.status, DownloadStatus.failed);
    expect(failed.error, isNotNull);
    expect([for (final s in await songs()) s.youtubeId], ['ddddddddddd']); // queue went on
    expect(File('${root.path}/songs/yt_ccccccccccc.part').existsSync(), isFalse);

    api.failingVideos.clear();
    manager().retry('ccccccccccc');
    await settle();
    expect(jobs().every((j) => j.status == DownloadStatus.done), isTrue);
    expect((await songs()).length, 2);
  });

  test('a missing cover does not fail the download', () async {
    api.imagesFail = true;
    await manager().enqueue(meta('eeeeeeeeeee', albumId: null));
    await settle();
    final song = (await songs()).single;
    expect(song.coverPath, isNull);
    expect(song.album, isNull);
  });

  test('clearFinished keeps failed jobs', () async {
    api.failingVideos.add('ccccccccccc');
    await manager().enqueueAll([meta('ccccccccccc'), meta('ddddddddddd')]);
    await settle();
    manager().clearFinished();
    expect([for (final j in jobs()) j.videoId], ['ccccccccccc']);
  });

  TrackMetadata named(
    String videoId,
    String title,
    String artist, {
    String? album,
    String? albumId,
    bool creditsResolved = false,
  }) => TrackMetadata(
    videoId: videoId,
    title: title,
    artist: artist,
    rawTitle: '$artist - $title (Official Video)',
    album: album,
    albumId: albumId,
    creditsResolved: creditsResolved,
  );

  test('same title and artist from another video is blocked', () async {
    await manager().enqueue(
      named(
        'aaaaaaaaaaa',
        'Moonlight',
        'Sfera Ebbasta',
        album: 'Rockstar International',
        albumId: '1',
      ),
    );
    await settle();

    final other = named(
      'zzzzzzzzzzz',
      '  MOONLIGHT ',
      'sfera  ebbasta',
      album: 'Rockstar',
      albumId: '1',
    );
    expect(await manager().findInLibrary(other), isNotNull);
    expect(await manager().enqueueAll([other]), 1); // linked to the edition, no second file
    expect(await manager().findInLibrary(named('yyyyyyyyyyy', 'Moonlight', 'Altro')), isNull);
    expect(api.downloadCalls, ['aaaaaaaaaaa']);
    expect((await songs()), hasLength(1));
  });

  test('duplicates inside one album batch are queued once', () async {
    final added = await manager().enqueueAll([
      named('aaaaaaaaaaa', 'Tran Tran', 'Sfera Ebbasta'),
      named('bbbbbbbbbbb', 'Tran Tran', 'Sfera Ebbasta'), // other edition
      named('ccccccccccc', 'Bang Bang', 'Sfera Ebbasta'),
    ]);
    expect(added, 2);
    await settle();
    expect((await songs()).length, 2);
  });

  test('the same title with another guest is another song, with known credits', () async {
    // Rockstar and its International edition, both from the catalog, which
    // gave the guests of both tracks.
    final added = await manager().enqueueAll([
      named(
        'aaaaaaaaaaa',
        'Bancomat',
        'Sfera Ebbasta',
        album: 'Rockstar',
        albumId: '1',
        creditsResolved: true,
      ),
      named(
        'bbbbbbbbbbb',
        'Bancomat',
        'Sfera Ebbasta, Tinie Tempah',
        album: 'Rockstar (International Version)',
        albumId: '2',
        creditsResolved: true,
      ),
    ]);
    expect(added, 2);
    await settle();
    expect(api.downloadCalls, ['aaaaaaaaaaa', 'bbbbbbbbbbb']);
  });

  test('a track whose guests the catalog does not know is not downloaded again', () async {
    // In the library with the guests the catalog resolved.
    await manager().enqueue(
      named(
        'aaaaaaaaaaa',
        'Bancomat',
        'Sfera Ebbasta, Tinie Tempah',
        album: 'Rockstar',
        albumId: '1',
        creditsResolved: true,
      ),
    );
    await settle();

    // The same track of the same album from another upload, this time with
    // only the primary artist credited: it is that song, not a second one
    // (the online album page says so too, so the counts agree).
    final other = named(
      'zzzzzzzzzzz',
      'Bancomat',
      'Sfera Ebbasta',
      album: 'Rockstar',
      albumId: '1',
    );
    expect(await manager().findInLibrary(other), isNotNull);
    await manager().enqueueAll([other]);
    await settle();
    expect(api.downloadCalls, ['aaaaaaaaaaa']);
    expect(await songs(), hasLength(1));
  });

  test('two batches queued at once do not download the same song twice', () async {
    // An album page and the sync engine deciding from the same library.
    final counts = await Future.wait([
      manager().enqueueAll([named('aaaaaaaaaaa', 'Cenere', 'Lazza')]),
      manager().enqueueAll([named('zzzzzzzzzzz', 'Cenere', 'Lazza')]),
    ]);
    await settle();
    expect(counts, [1, 0]);
    expect(api.downloadCalls, ['aaaaaaaaaaa']);
    expect(await songs(), hasLength(1));
  });

  test('a queued song that reaches the library meanwhile is skipped', () async {
    await db
        .into(db.songs)
        .insert(
          SongsCompanion.insert(
            title: 'Moonlight',
            artist: 'Sfera Ebbasta',
            filePath: 'songs/x.m4a',
          ),
        );
    // Bypass the enqueue check to simulate the race.
    container.read(downloadManagerProvider.notifier).state = [
      DownloadJob(meta: named('aaaaaaaaaaa', 'Moonlight', 'Sfera Ebbasta')),
    ];
    await manager().enqueue(named('bbbbbbbbbbb', 'Altra', 'X')); // starts the worker
    await settle();
    expect(jobs().first.status, DownloadStatus.duplicate);
    expect(api.downloadCalls, ['bbbbbbbbbbb']);
  });

  test(
    'a song already here from another edition shows in this album too, not downloaded again',
    () async {
      // "Rockstar (International Version)": tracks 1 and 2.
      await manager().enqueueAll([meta('aaaaaaaaaaa'), meta('bbbbbbbbbbb', track: 2)]);
      await settle();
      final downloads = api.downloadCalls.length;

      // "Rockstar": the same video as track 1, plus a song of its own.
      TrackMetadata rockstar(String id, int track) => TrackMetadata(
        videoId: id,
        title: 'Brano $id',
        artist: 'Artista',
        rawTitle: 'Brano $id',
        album: 'Disco (Altra edizione)',
        albumId: '600',
        trackNumber: track,
        year: 2018,
      );
      expect(
        await manager().enqueueAll([rockstar('aaaaaaaaaaa', 3), rockstar('ccccccccccc', 1)]),
        2,
      );
      await settle();
      expect(api.downloadCalls.length, downloads + 1); // only the new song

      final all = await songs();
      expect(all, hasLength(3));
      final edition = findAlbum(all, 'id:600|name:disco (altra edizione)')!;
      expect([for (final s in edition.songs) s.title], ['Brano ccccccccccc', 'Brano aaaaaaaaaaa']);
      expect(edition.songs.last.trackNumber, 3);
      // Still in its first album, at its place there.
      expect(findAlbum(all, 'id:500|name:disco')!.songs.first.title, 'Brano aaaaaaaaaaa');

      // Asked again: nothing new.
      expect(await manager().enqueueAll([rockstar('aaaaaaaaaaa', 3)]), 0);
    },
  );
}
