import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:liveplayer/core/app_paths.dart';
import 'package:liveplayer/data/db/database.dart';
import 'package:liveplayer/data/remote/lp_api.dart';
import 'package:liveplayer/data/remote/remote_models.dart';
import 'package:liveplayer/features/downloads/download_manager.dart';
import 'package:liveplayer/features/releases/release_notifier.dart';
import 'package:liveplayer/features/releases/release_prompt.dart';
import 'package:liveplayer/features/releases/releases.dart';
import 'package:liveplayer/features/settings/settings.dart';
import 'package:liveplayer/providers.dart';
import 'package:material_ui/material_ui.dart';

import 'fake_api.dart';

class _Notifier implements ReleaseNotifier {
  int asked = 0;
  final updates = <List<String>>[];

  @override
  Future<void> askPermission() async => asked++;

  @override
  Future<void> update(List<AlbumSummary> releases, {required bool quiet}) async =>
      updates.add([for (final r in releases) r.name]);
}

void main() {
  late Directory root;
  late AppDatabase db;
  late FakeLpApi api;
  late _Notifier notifier;

  const single = AlbumSummary(
    albumId: '10',
    name: 'Acqua Santa',
    artist: 'Shiva',
    trackCount: 1,
    recordType: 'single',
  );
  const album = AlbumSummary(
    albumId: '11',
    name: 'Disco',
    artist: 'Shiva',
    trackCount: 9,
    recordType: 'album',
  );

  setUp(() async {
    root = await Directory.systemTemp.createTemp('lp_releases');
    await Directory('${root.path}/songs').create();
    await Directory('${root.path}/covers').create();
    db = AppDatabase(NativeDatabase.memory());
    notifier = _Notifier();
    api = FakeLpApi()
      ..artists = const [ArtistSummary(artistId: '1', name: 'Shiva')]
      ..catalogAlbums['10'] = const AlbumInfo(
        albumId: '10',
        name: 'Acqua Santa',
        artist: 'Shiva',
        tracks: [AlbumTrack(title: 'Acqua Santa', artist: 'Shiva', videoId: 'acqua______')],
      );
  });
  tearDown(() async {
    await db.close();
    await root.delete(recursive: true);
  });

  List<Override> overrides() => [
    appPathsProvider.overrideWithValue(AppPaths(root)),
    databaseProvider.overrideWithValue(db),
    apiProvider.overrideWithValue(api),
    releaseNotifierProvider.overrideWithValue(notifier),
  ];

  ProviderContainer make() {
    final c = ProviderContainer(overrides: overrides());
    addTearDown(c.dispose);
    c.listen(newReleasesProvider, (_, _) {});
    c.listen(favoriteArtistsProvider, (_, _) {});
    return c;
  }

  test('the heart is given by name, and taken away', () async {
    final c = make();
    final favorites = c.read(favoriteArtistsProvider.notifier);
    await favorites.toggle('SHIVA');
    expect(api.favorites.single.artistId, '1');
    expect(c.read(favoriteArtistsProvider).value, hasLength(1));
    expect(notifier.asked, 1);
    await favorites.toggle('Shiva');
    expect(api.favorites, isEmpty);
    // Not in the catalog.
    await expectLater(favorites.toggle('Nessuno'), throwsA(isA<ApiException>()));
    // The server is off: nothing changes here either.
    api.serverDown = true;
    await expectLater(favorites.toggle('Shiva'), throwsA(isA<ApiException>()));
    expect(c.read(favoriteArtistsProvider).value, isEmpty);
  });

  test('what is in the library is not asked about, on any device', () async {
    await db
        .into(db.songs)
        .insert(
          SongsCompanion.insert(title: 'Acqua Santa', artist: 'Shiva', filePath: 'songs/a.m4a'),
        );
    api.releases = const [single, album];
    final c = make();
    await c.read(newReleasesProvider.notifier).check();
    expect(c.read(newReleasesProvider), [album]);
    expect(api.answered, ['10']);
    expect(notifier.updates.last, ['Disco']);
  });

  test('no is for ever, yes downloads, and not on YouTube yet asks again', () async {
    api.releases = const [single, album];
    final c = make();
    final releases = c.read(newReleasesProvider.notifier);
    await releases.check();
    expect(c.read(newReleasesProvider), hasLength(2));

    expect(await releases.download(single), ReleaseDownload.queued);
    expect(c.read(downloadManagerProvider).map((j) => j.videoId), contains('acqua______'));
    expect(api.answered, ['10']);

    api.catalogAlbums['11'] = const AlbumInfo(
      albumId: '11',
      name: 'Disco',
      artist: 'Shiva',
      tracks: [AlbumTrack(title: 'Uno', artist: 'Shiva')],
    );
    expect(await releases.download(album), ReleaseDownload.notOnYouTube);
    expect(api.answered, isNot(contains('11')));
    await releases.check();
    expect(c.read(newReleasesProvider), isEmpty); // not twice in a session

    await releases.refuse(album);
    expect(api.answered, contains('11'));
    // The download ends before its folder goes.
    while (c.read(downloadManagerProvider).any((j) => j.isActive)) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
  });

  testWidgets('asks about one release at a time, not over another page', (tester) async {
    api.releases = const [single, album];
    final key = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      ProviderScope(
        overrides: overrides(),
        child: MaterialApp(
          navigatorKey: key,
          home: const ReleasePrompt(child: Scaffold(body: Text('casa'))),
        ),
      ),
    );
    final c = ProviderScope.containerOf(tester.element(find.text('casa')));
    key.currentState!.push(MaterialPageRoute<void>(builder: (_) => const Text('player')));
    await tester.pumpAndSettle();
    await tester.runAsync(() => c.read(newReleasesProvider.notifier).check());
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);

    key.currentState!.pop();
    await tester.pumpAndSettle();
    expect(find.text('Nuovo singolo'), findsOneWidget);
    expect(find.text('Acqua Santa'), findsOneWidget);
    await tester.tap(find.text('No'));
    await tester.pumpAndSettle();
    expect(api.answered, ['10']);
    expect(find.text('Nuovo album'), findsOneWidget);
    expect(find.text('Shiva · 9 brani'), findsOneWidget);
    await tester.tapAt(const Offset(5, 5)); // outside: later
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(api.answered, ['10']);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  });
}
