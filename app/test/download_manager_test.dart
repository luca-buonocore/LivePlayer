import 'dart:async';
import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liveplayer/core/app_paths.dart';
import 'package:liveplayer/data/db/database.dart';
import 'package:liveplayer/data/remote/lp_api.dart';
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
    expect(added, (queued: 1, linked: 0));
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
    // Put on the edition, no second file.
    expect(await manager().enqueueAll([other]), (queued: 0, linked: 1));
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
    expect(added, (queued: 2, linked: 0));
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
    expect(added, (queued: 2, linked: 0));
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
    expect(counts, [(queued: 1, linked: 0), (queued: 0, linked: 0)]);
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
      expect(await manager().enqueueAll([rockstar('aaaaaaaaaaa', 3), rockstar('ccccccccccc', 1)]), (
        queued: 1,
        linked: 1,
      ));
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
      expect(await manager().enqueueAll([rockstar('aaaaaaaaaaa', 3)]), (queued: 0, linked: 0));
    },
  );

  TrackMetadata track(String id, String title, String album, String albumId, {int? seconds}) =>
      TrackMetadata(
        videoId: id,
        title: title,
        artist: 'Artista',
        rawTitle: title,
        durationSec: seconds,
        album: album,
        albumId: albumId,
        trackNumber: 1,
      );

  test('the same title on another album, of another length, is another song', () async {
    await manager().enqueue(track('aaaaaaaaaaa', 'Intro', 'Primo', '1', seconds: 60));
    await settle();

    // "Intro" of the next album: 95 seconds, not the one of 60 already here.
    expect(
      await manager().enqueueAll([track('bbbbbbbbbbb', 'Intro', 'Secondo', '2', seconds: 95)]),
      (queued: 1, linked: 0),
    );
    await settle();
    expect(api.downloadCalls, ['aaaaaaaaaaa', 'bbbbbbbbbbb']);
    final all = await songs();
    expect(findAlbum(all, 'id:2|name:secondo')!.songs.single.youtubeId, 'bbbbbbbbbbb');
    expect(findAlbum(all, 'id:1|name:primo')!.songs.single.youtubeId, 'aaaaaaaaaaa');

    // The same song on another edition (the same length, give or take a
    // few seconds): put on it, not downloaded again.
    expect(
      await manager().enqueueAll([
        track('ccccccccccc', 'Intro', 'Primo (Deluxe)', '3', seconds: 62),
      ]),
      (queued: 0, linked: 1),
    );
    await settle();
    expect(api.downloadCalls, hasLength(2));
  });

  test('two editions queued together: the second one gets the songs they share', () async {
    await manager().enqueueAll([
      track('aaaaaaaaaaa', 'Uno', 'Disco', '1'),
      track('bbbbbbbbbbb', 'Due', 'Disco', '1'),
    ]);
    // The deluxe edition, while those are still coming (other videos).
    expect(
      await manager().enqueueAll([
        track('ccccccccccc', 'Uno', 'Disco (Deluxe)', '2'),
        track('ddddddddddd', 'Due', 'Disco (Deluxe)', '2'),
        track('eeeeeeeeeee', 'Tre', 'Disco (Deluxe)', '2'),
      ]),
      (queued: 3, linked: 0),
    );
    await settle();
    // Give the links of the last download a moment.
    await Future<void>.delayed(const Duration(milliseconds: 50));

    expect(api.downloadCalls, ['aaaaaaaaaaa', 'bbbbbbbbbbb', 'eeeeeeeeeee']);
    final all = await songs();
    expect([for (final s in findAlbum(all, 'id:2|name:disco (deluxe)')!.songs) s.title]..sort(), [
      'Due',
      'Tre',
      'Uno',
    ]);
    expect(findAlbum(all, 'id:1|name:disco')!.songs, hasLength(2));
  });

  test('a song deleted after its download can be downloaded again', () async {
    await manager().enqueue(meta('aaaaaaaaaaa'));
    await settle();
    final song = (await songs()).single;
    await container.read(libraryServiceProvider).deleteSong(song);

    // The finished job is still in the list: it must not block the song.
    expect(await manager().enqueue(meta('aaaaaaaaaaa')), isTrue);
    await settle();
    expect(await songs(), hasLength(1));
  });

  test('YouTube refusing the server: the queue waits, nothing is lost', () async {
    api.failures['aaaaaaaaaaa'] = ApiErrorKind.rateLimited;
    await manager().enqueueAll([meta('aaaaaaaaaaa'), meta('bbbbbbbbbbb', track: 2)]);
    await settle();

    // Not "unavailable": still queued, with the reason, and the others wait.
    final waiting = jobs().first;
    expect(waiting.status, DownloadStatus.queued);
    expect(waiting.error?.kind, ApiErrorKind.rateLimited);
    expect(manager().isWaiting, isTrue);
    expect(api.downloadCalls, ['aaaaaaaaaaa']);

    // Later (the timer, or the app back in the foreground).
    api.failures.clear();
    manager().resume();
    await settle();
    expect(jobs().every((j) => j.status == DownloadStatus.done), isTrue);
    expect(await songs(), hasLength(2));
  });

  test('the server away: the queue waits instead of failing every song', () async {
    api.serverDown = true;
    await manager().enqueueAll([meta('aaaaaaaaaaa'), meta('bbbbbbbbbbb', track: 2)]);
    await settle();
    expect(jobs().map((j) => j.status), everyElement(DownloadStatus.queued));
    expect(jobs().first.error?.kind, ApiErrorKind.unreachable);
    expect(api.downloadCalls, ['aaaaaaaaaaa']); // not one try per song

    api.serverDown = false;
    manager().resume();
    await settle();
    expect(await songs(), hasLength(2));
  });

  test('a track that fails on its own is tried again after the others', () async {
    api.failures['aaaaaaaaaaa'] = ApiErrorKind.server;
    await manager().enqueueAll([meta('aaaaaaaaaaa'), meta('bbbbbbbbbbb', track: 2)]);
    await settle();
    expect(api.downloadCalls, [
      'aaaaaaaaaaa',
      'bbbbbbbbbbb',
      for (var i = 1; i < DownloadManager.maxAttempts; i++) 'aaaaaaaaaaa',
    ]);
    final failed = jobs().singleWhere((j) => j.videoId == 'aaaaaaaaaaa');
    expect(failed.status, DownloadStatus.failed);
    expect(failed.attempts, DownloadManager.maxAttempts);

    // A video YouTube does not have is not tried again.
    api.downloadCalls.clear();
    api.failures['ccccccccccc'] = ApiErrorKind.notFound;
    await manager().enqueue(meta('ccccccccccc', track: 3));
    await settle();
    expect(api.downloadCalls, ['ccccccccccc']);
  });

  test('a big batch over a big library is queued quickly', () async {
    await db.batch((b) {
      for (var i = 0; i < 2000; i++) {
        b.insert(
          db.songs,
          SongsCompanion.insert(
            youtubeId: Value('L${'$i'.padLeft(10, '0')}'),
            title: 'Canzone $i',
            artist: 'Artista $i',
            filePath: 'songs/$i.m4a',
          ),
        );
      }
    });
    api.serverDown = true; // only the queuing is timed
    final watch = Stopwatch()..start();
    final result = await manager().enqueueAll([
      for (var i = 0; i < 600; i++)
        TrackMetadata(
          videoId: 'N${'$i'.padLeft(10, '0')}',
          title: 'Nuova $i',
          artist: 'Altro $i',
          rawTitle: 'Nuova $i',
        ),
    ]);
    // It took about 11 seconds, comparing every track with every song.
    expect(watch.elapsed, lessThan(const Duration(seconds: 2)));
    expect(result.queued, 600);
  });

  test('the queue goes on after the app is closed', () async {
    final store = DownloadQueueStore(File('${root.path}/downloads.json'));
    ProviderContainer launch() => ProviderContainer(
      overrides: [
        appPathsProvider.overrideWithValue(AppPaths(root)),
        databaseProvider.overrideWithValue(db),
        apiProvider.overrideWithValue(api),
        downloadQueueStoreProvider.overrideWithValue(store),
      ],
    );
    Future<void> settleIn(ProviderContainer c) async {
      for (var i = 0; i < 400; i++) {
        final all = c.read(downloadManagerProvider);
        if (all.isNotEmpty && !all.any((j) => j.isActive)) return;
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
    }

    final before = launch();
    final manager = before.read(downloadManagerProvider.notifier);
    api.failures['ccccccccccc'] = ApiErrorKind.notFound;
    await manager.enqueue(meta('ccccccccccc', track: 3));
    await settleIn(before);
    api.serverDown = true; // the app is closed while these wait
    await manager.enqueueAll([meta('aaaaaaaaaaa'), meta('bbbbbbbbbbb', track: 2)]);
    await manager.saveNow();
    before.dispose();
    // A partial download of the closed app.
    final leftover = File('${root.path}/songs/yt_zzzzzzzzzzz.part')..writeAsBytesSync([1]);

    api.serverDown = false;
    api.downloadCalls.clear();
    final after = launch();
    after.read(downloadManagerProvider);
    await settleIn(after);
    expect(api.downloadCalls, ['aaaaaaaaaaa', 'bbbbbbbbbbb']); // not the unavailable one
    expect(await songs(), hasLength(2));
    final unavailable = after.read(downloadManagerProvider.notifier).jobFor('ccccccccccc')!;
    expect(unavailable.status, DownloadStatus.failed);
    expect(leftover.existsSync(), isFalse);
    after.dispose();
  });

  group('removing a job', () {
    Future<void> until(bool Function() ok) async {
      for (var i = 0; i < 400 && !ok(); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      expect(ok(), isTrue);
    }

    test('while the server prepares the file: nothing is saved', () async {
      api.holdBeforeData = Completer<void>();
      await manager().enqueueAll([meta('aaaaaaaaaaa'), meta('bbbbbbbbbbb', track: 2)]);
      await until(() => api.downloadCalls.contains('aaaaaaaaaaa'));

      manager().remove('aaaaaaaaaaa');
      expect(manager().jobFor('aaaaaaaaaaa'), isNull);
      api.holdBeforeData!.complete();
      await settle();

      expect([for (final s in await songs()) s.youtubeId], ['bbbbbbbbbbb']);
      expect(File('${root.path}/songs/yt_aaaaaaaaaaa.m4a').existsSync(), isFalse);
      expect(File('${root.path}/songs/yt_aaaaaaaaaaa.part').existsSync(), isFalse);
      expect(manager().jobFor('aaaaaaaaaaa'), isNull); // not back as failed
    });

    test('halfway through the download: it stops there', () async {
      api.holdHalfway = Completer<void>();
      await manager().enqueue(meta('aaaaaaaaaaa'));
      await until(() => manager().jobFor('aaaaaaaaaaa')?.received == 500);

      manager().remove('aaaaaaaaaaa');
      api.holdHalfway!.complete();
      await settle();
      await Future<void>.delayed(const Duration(milliseconds: 50));

      expect(await songs(), isEmpty);
      expect(jobs(), isEmpty);
      expect(Directory('${root.path}/songs').listSync(), isEmpty);
    });

    test('removed and queued again: it downloads once', () async {
      api.holdBeforeData = Completer<void>();
      await manager().enqueue(meta('aaaaaaaaaaa'));
      await until(() => api.downloadCalls.isNotEmpty);
      manager().remove('aaaaaaaaaaa');
      expect(await manager().enqueue(meta('aaaaaaaaaaa')), isTrue);
      api.holdBeforeData!.complete();
      await settle();

      expect(jobs().single.status, DownloadStatus.done);
      expect((await songs()).length, 1);
    });
  });

  test('a track coming with another video shows that job', () async {
    api.holdBeforeData = Completer<void>();
    // The same song on two editions: one download, two albums.
    final std = meta('aaaaaaaaaaa');
    final deluxe = TrackMetadata(
      videoId: 'ddddddddddd',
      title: std.title,
      artist: std.artist,
      rawTitle: std.rawTitle,
      durationSec: std.durationSec,
      album: 'Disco (Deluxe)',
      albumId: '600',
      trackNumber: 1,
      trackCount: 12,
      year: 2026,
      matched: true,
    );
    await manager().enqueue(std);
    expect(await manager().enqueue(deluxe), isTrue);

    final owner = DownloadManager.jobCovering(jobs(), 'ddddddddddd');
    expect(owner?.videoId, 'aaaaaaaaaaa');
    expect(owner!.isActive, isTrue);
    api.holdBeforeData!.complete();
    await settle();
    await Future<void>.delayed(const Duration(milliseconds: 100)); // put on the deluxe too
    // Once here, the album page finds the song in the library.
    expect((await songs()).single.youtubeId, 'aaaaaaaaaaa');
    expect(DownloadManager.jobCovering(jobs(), 'ddddddddddd'), isNull);
  });

  test('after the first song, three download at the same time', () async {
    api.downloadDelay = const Duration(milliseconds: 30);
    await manager().enqueueAll([for (var i = 0; i < 7; i++) meta('abcdefg'[i] * 11, track: i + 1)]);
    await settle();
    expect(await songs(), hasLength(7));
    expect(api.mostAtOnce, DownloadManager.parallelDownloads);
  });

  test('songs of one album arriving together download its cover once', () async {
    api.downloadDelay = const Duration(milliseconds: 30);
    api.imageDelay = const Duration(milliseconds: 60);
    // The first song (another album) goes alone, the next three together.
    await manager().enqueueAll([
      meta('aaaaaaaaaaa', albumId: '400'),
      for (var i = 1; i < 4; i++) meta('abcd'[i] * 11, track: i + 1),
    ]);
    await settle();
    final all = await songs();
    expect(all, hasLength(4));
    expect({for (final s in all) s.coverPath}, hasLength(2));
    expect(api.imageCalls, 2);
  });
}
