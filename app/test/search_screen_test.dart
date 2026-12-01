import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liveplayer/core/app_paths.dart';
import 'package:liveplayer/core/theme.dart';
import 'package:liveplayer/data/db/database.dart';
import 'package:liveplayer/data/remote/lp_api.dart';
import 'package:liveplayer/data/remote/remote_models.dart';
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

  testWidgets('a partly downloaded album opens the online page to get the rest', (tester) async {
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
      addedAt: DateTime(2026),
    );
    await search(tester, 'vera baddie', library: [one]);
    expect(find.textContaining('in parte scaricato'), findsOneWidget);
    expect(find.text('Vera Baddie'), findsOneWidget); // listed once
    await tester.tap(find.text('Vera Baddie'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(RemoteAlbumScreen), findsOneWidget);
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
