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
import 'package:liveplayer/features/library/album_check.dart';
import 'package:liveplayer/features/library/album_check_controller.dart';
import 'package:liveplayer/features/settings/settings.dart';
import 'package:liveplayer/providers.dart';

import 'fake_api.dart';

void main() {
  late Directory root;
  late AppDatabase db;
  late FakeLpApi api;
  late ProviderContainer container;

  AlbumTrack t(int n, String title, String videoId) => AlbumTrack(
    title: title,
    artist: 'Artista',
    trackNumber: n,
    durationSec: 200,
    videoId: videoId,
  );

  setUp(() async {
    root = await Directory.systemTemp.createTemp('lp_check');
    await Directory('${root.path}/songs').create();
    await Directory('${root.path}/covers').create();
    db = AppDatabase(NativeDatabase.memory());
    api = FakeLpApi()
      ..catalogAlbums['500'] = AlbumInfo(
        albumId: '500',
        name: 'Disco',
        artist: 'Artista',
        artworkUrl: 'https://cdn.example/disco.jpg',
        tracks: [
          t(1, 'Uno', 'uno________'),
          t(2, 'Due', 'due________'),
          t(3, 'Tre', 'tre________'),
          t(4, 'Quattro', 'quattro____'),
        ],
      );
    container = ProviderContainer(
      overrides: [
        appPathsProvider.overrideWithValue(AppPaths(root)),
        databaseProvider.overrideWithValue(db),
        apiProvider.overrideWithValue(api),
      ],
    );
    container.listen(albumCheckProvider, (_, _) {});
    container.listen(songsProvider, (_, _) {});
  });

  tearDown(() async {
    container.dispose();
    await db.close();
    await root.delete(recursive: true);
  });

  AlbumChecker checker() => container.read(albumCheckProvider.notifier);
  AlbumCheckState state() => container.read(albumCheckProvider);
  List<String> issues() => [
    for (final r in state().reports)
      for (final i in r.issues) '${i.kind.name}:${i.song?.title ?? i.track?.title ?? ''}',
  ];

  Future<Song> song(String title, String videoId, {int? track, bool file = true}) async {
    final path = 'songs/yt_$videoId.m4a';
    if (file) await File('${root.path}/$path').writeAsBytes([1, 2, 3]);
    return db
        .into(db.songs)
        .insertReturning(
          SongsCompanion.insert(
            title: title,
            artist: 'Artista',
            youtubeId: Value(videoId),
            album: const Value('Disco'),
            albumId: const Value('500'),
            trackNumber: Value(track),
            durationMs: const Value(200000),
            filePath: path,
          ),
        );
  }

  Future<void> settle() async {
    for (var i = 0; i < 400; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
      final busy = container.read(downloadManagerProvider).any((j) => j.isActive);
      if (!busy && !state().reports.any((r) => r.busy)) break;
    }
    await Future<void>.delayed(const Duration(milliseconds: 400)); // the reports follow
  }

  Future<void> library() async {
    await song('Uno', 'uno________', track: 1);
    await song('Uno', 'unocopy____', track: 1); // the same track again
    await song('Tre', 'tre________', track: 2, file: false); // number 3, and no file
    await song('Altro', 'altro______', track: 5); // not on the album
  }

  test('finds what is wrong, with one quick call per album', () async {
    await library();
    await checker().start();

    expect(state().finished, isTrue);
    expect(issues(), [
      'missing:Due',
      'missing:Quattro',
      'duplicate:Uno',
      'notInTracklist:Altro',
      'wrongNumber:Tre',
      'noAudio:Tre',
      'noCover:',
    ]);
    expect(api.tracklistCalls, 1);
    expect(api.albumCalls, 0); // no YouTube searches to check
  });

  test('"Sistema" fixes the safe problems, then asks for the rest', () async {
    await library();
    await checker().start();
    final message = await checker().fixAll(state().reports.single.key);
    await settle();

    expect(message, contains('2 brani in arrivo'));
    expect(api.albumCalls, 1); // the videos of the missing tracks
    final songs = await db.select(db.songs).get();
    final byTitle = {for (final s in songs) '${s.title}:${s.youtubeId}': s};
    expect(byTitle.keys.toSet(), {
      'Uno:uno________',
      'Tre:tre________',
      'Altro:altro______',
      'Due:due________',
      'Quattro:quattro____',
    });
    expect(byTitle['Tre:tre________']!.trackNumber, 3);
    expect(File('${root.path}/songs/yt_tre________.m4a').existsSync(), isTrue);
    expect(byTitle['Uno:uno________']!.coverPath, startsWith('covers/album_500'));
    // Taking a song away is asked one by one.
    expect(issues(), ['notInTracklist:Altro']);

    final altro = state().reports.single.issues.single;
    await checker().fix(state().reports.single.key, altro);
    await settle();
    expect(issues(), isEmpty);
    expect((await db.select(db.songs).get()).map((s) => s.title), isNot(contains('Altro')));
  });

  test('a song in the wrong version is swapped for the track', () async {
    await song('Uno', 'uno________', track: 1);
    final wrong = await song('Due', 'duevideo___', track: 2);
    await checker().start();
    // The file says how long it really is: simulated with the stored length.
    await (db.update(
      db.songs,
    )..where((s) => s.id.equals(wrong.id))).write(const SongsCompanion(durationMs: Value(290000)));
    await Future<void>.delayed(const Duration(milliseconds: 400));
    final issue = state().reports.single.issues.firstWhere(
      (i) => i.kind == AlbumIssueKind.wrongLength,
    );
    expect(issue.safe, isFalse);

    await checker().fix(state().reports.single.key, issue);
    await settle();
    final songs = await db.select(db.songs).get();
    expect(songs.map((s) => s.youtubeId), containsAll(['uno________', 'due________']));
    expect(songs.map((s) => s.youtubeId), isNot(contains('duevideo___')));
  });

  test('an old server: the full album instead', () async {
    api.noTracklist = true;
    await song('Uno', 'uno________', track: 1);
    await checker().start();
    expect(api.albumCalls, 1);
    expect(issues(), containsAll(['missing:Due', 'missing:Tre']));
  });

  test('the server away stops the check, to try again', () async {
    await song('Uno', 'uno________', track: 1);
    api.serverDown = true;
    await checker().start();
    expect(state().error?.kind, ApiErrorKind.unreachable);
    expect(state().finished, isFalse);
  });

  test('several albums are checked at once, listed in library order', () async {
    for (var n = 0; n < 8; n++) {
      final id = '${600 + n}';
      api.catalogAlbums[id] = AlbumInfo(
        albumId: id,
        name: 'Album $n',
        artist: 'Artista',
        tracks: [t(1, 'Brano $n', 'video${'$n'.padLeft(6, '0')}')],
      );
      await db
          .into(db.songs)
          .insert(
            SongsCompanion.insert(
              title: 'Brano $n',
              artist: 'Artista',
              album: Value('Album $n'),
              albumId: Value(id),
              trackNumber: const Value(1),
              durationMs: const Value(200000),
              filePath: 'songs/$n.m4a',
            ),
          );
      await File('${root.path}/songs/$n.m4a').writeAsBytes([1, 2, 3]);
    }
    api.tracklistDelay = const Duration(milliseconds: 40);
    await checker().start();

    expect(state().finished, isTrue);
    expect(state().reports, hasLength(8));
    expect(api.tracklistsAtOnce, AlbumChecker.checksAtOnce);
    final names = [for (final r in state().reports) r.album.name];
    final inLibrary = [...names]..sort();
    expect(names, inLibrary); // the library sorts them by name here
  });
}
