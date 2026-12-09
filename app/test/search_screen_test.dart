import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liveplayer/core/app_paths.dart';
import 'package:liveplayer/core/theme.dart';
import 'package:liveplayer/data/db/database.dart';
import 'package:liveplayer/data/remote/lp_api.dart';
import 'package:liveplayer/data/remote/remote_models.dart';
import 'package:liveplayer/features/library/album_screen.dart';
import 'package:liveplayer/features/search/remote_album_screen.dart';
import 'package:liveplayer/features/search/search_screen.dart';
import 'package:liveplayer/features/settings/settings.dart';
import 'package:liveplayer/providers.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fake_api.dart';

void main() {
  late FakeLpApi api;

  setUp(() {
    api = FakeLpApi();
    SharedPreferences.setMockInitialValues({});
  });

  Future<void> search(WidgetTester tester, String query, {List<Song> library = const []}) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          // Empty library: these artists/albums are only online.
          songsProvider.overrideWith((ref) => Stream.value(library)),
          playlistsProvider.overrideWith((ref) => Stream.value(const [])),
          appPathsProvider.overrideWithValue(AppPaths(Directory.systemTemp)),
          apiProvider.overrideWithValue(api),
          initialSettingsProvider.overrideWithValue(
            const AppSettings(serverUrl: 'http://x', apiKey: 'k'),
          ),
        ],
        child: MaterialApp(theme: buildTheme(), home: const SearchScreen()),
      ),
    );
    if (query.isEmpty) return;
    await tester.enterText(find.byType(TextField), query);
    await tester.pump(const Duration(milliseconds: 700)); // debounce
    await tester.pump();
    await tester.pump();
  }

  testWidgets('Home: the albums played lately, with their cover', (tester) async {
    SharedPreferences.setMockInitialValues({
      // Newest first; a deleted album and playlist are skipped.
      'home.recentPlays': ['album|id:gone', 'album|id:9', 'playlist|5', 'album|id:7'],
    });
    Song song(int id, String album, String albumId) => Song(
      id: id,
      title: 'Brano $id',
      artist: 'Anna Pepe',
      album: album,
      albumId: albumId,
      filePath: 'songs/$id.m4a',
      creditsResolved: false,
      addedAt: DateTime(2026),
    );
    await search(tester, '', library: [song(1, 'Vera Baddie', '9'), song(2, 'Lingerie', '7')]);
    await tester.pump();
    await tester.pump();
    expect(find.text('Home'), findsWidgets);
    expect(find.text('ASCOLTATI DI RECENTE'), findsOneWidget);
    expect(find.text('Vera Baddie'), findsOneWidget);
    expect(find.text('Lingerie'), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('Vera Baddie')).dx,
      lessThan(tester.getTopLeft(find.text('Lingerie')).dx),
    );
  });

  testWidgets('artists and albums not in the library are shown', (tester) async {
    api
      ..artists = const [ArtistSummary(artistId: '1', name: 'Anna Pepe', albumCount: 5)]
      ..albums = const [
        AlbumSummary(albumId: '9', name: 'Vera Baddie', artist: 'Anna Pepe', trackCount: 12),
      ];
    await search(tester, 'anna');
    expect(find.text('Anna Pepe'), findsOneWidget);
    expect(find.text('Vera Baddie'), findsOneWidget);
    expect(find.textContaining('non disponibili'), findsNothing);
  });

  testWidgets('an album in the library is found on the device, without going online', (
    tester,
  ) async {
    api.albums = const [
      AlbumSummary(albumId: '9', name: 'Vera Baddie', artist: 'Anna Pepe', trackCount: 12),
    ];
    final one = Song(
      id: 1,
      title: '30°C',
      artist: 'Anna Pepe',
      album: 'Vera Baddie',
      albumId: '9',
      filePath: 'songs/a.m4a',
      creditsResolved: false,
      addedAt: DateTime(2026),
    );
    await search(tester, 'vera baddie', library: [one]);
    expect(find.textContaining('nella libreria'), findsOneWidget);
    expect(api.searchCalls, 0); // nothing asked to the server
    expect(find.text('Cerca anche online'), findsOneWidget);

    // On request it searches online too: the album is listed once, marked
    // as partly downloaded, and still opens from the device.
    await tester.tap(find.text('Cerca anche online'));
    await tester.pump();
    await tester.pump();
    expect(api.searchCalls, 1);
    expect(find.textContaining('in parte scaricato'), findsOneWidget);
    expect(find.text('Vera Baddie'), findsOneWidget);
    await tester.tap(find.text('Vera Baddie'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(AlbumScreen), findsOneWidget);
    expect(find.byType(RemoteAlbumScreen), findsNothing);
  });

  testWidgets('long press on a library album opens the album menu', (tester) async {
    final one = Song(
      id: 1,
      title: '30°C',
      artist: 'Anna Pepe',
      album: 'Vera Baddie',
      albumId: '9',
      filePath: 'songs/a.m4a',
      creditsResolved: false,
      addedAt: DateTime(2026),
    );
    await search(tester, 'vera', library: [one]);
    await tester.longPress(find.text('Vera Baddie'));
    await tester.pumpAndSettle();
    expect(find.text('Aggiungi a playlist'), findsOneWidget);
    expect(find.text("Scarica il resto dell'album"), findsOneWidget);
  });

  testWidgets('nothing in the library: it searches online by itself', (tester) async {
    await search(tester, 'geolier');
    expect(api.searchCalls, 1);
    expect(find.text('geolier (Official Audio)'), findsOneWidget);
  });

  testWidgets('only official channels at first; the others on request, at the bottom', (
    tester,
  ) async {
    api.unofficial = const [
      RemoteResult(videoId: 'vid00000002', title: 'geolier [testo]', channel: 'Fan Lyrics'),
    ];
    await search(tester, 'geolier');
    expect(find.text('geolier (Official Audio)'), findsOneWidget);
    expect(find.text('geolier [testo]'), findsNothing);

    final others = find.text('Cerca anche nei canali non verificati');
    await tester.scrollUntilVisible(others, 200, scrollable: find.byType(Scrollable).first);
    await tester.tap(others);
    await tester.pump();
    await tester.pump();
    expect(find.text('geolier [testo]'), findsOneWidget);
    expect(find.text('geolier (Official Audio)'), findsOneWidget);
    expect(others, findsNothing);
  });

  testWidgets('recent searches are shown and run again with a tap', (tester) async {
    SharedPreferences.setMockInitialValues({
      'search.history': ['geolier', 'anna'],
    });
    await search(tester, '');
    await tester.pump();
    expect(find.text('RICERCHE RECENTI'), findsOneWidget);
    await tester.tap(find.text('anna'));
    await tester.pump(const Duration(milliseconds: 700));
    await tester.pump();
    expect(find.text('anna (Official Audio)'), findsOneWidget);
    // The repeated search goes back to the top.
    await tester.tap(find.byIcon(Icons.close_outlined).first);
    await tester.pump();
    expect(
      tester
          .widgetList<Text>(find.descendant(of: find.byType(ListTile), matching: find.byType(Text)))
          .map((t) => t.data)
          .take(2),
      ['anna', 'geolier'],
    );
  });

  testWidgets('an outdated server is reported instead of hiding results', (tester) async {
    api.catalogError = const ApiException(ApiErrorKind.notFound, 'HTTP 404');
    await search(tester, 'anna');
    expect(find.textContaining('versione vecchia'), findsOneWidget);
    // The YouTube songs still work.
    expect(find.text('anna (Official Audio)'), findsOneWidget);
  });
}
