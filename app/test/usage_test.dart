import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liveplayer/data/db/database.dart';
import 'package:liveplayer/features/settings/settings.dart';
import 'package:liveplayer/features/usage/usage.dart';
import 'package:liveplayer/features/usage/usage_consent.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Sink implements UsageSink {
  final enabled = <bool>[];
  final events = <(String, Map<String, Object>)>[];

  @override
  void setEnabled(bool on) => enabled.add(on);

  @override
  void capture(String event, Map<String, Object> properties) => events.add((event, properties));
}

Song _song(int id, String? album) => Song(
  id: id,
  title: 't$id',
  artist: 'X',
  album: album,
  filePath: 'songs/$id.m4a',
  addedAt: DateTime(2026),
  creditsResolved: true,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  late _Sink sink;
  late ProviderContainer container;

  Future<void> open(WidgetTester tester, {bool? answer, bool withKey = true}) async {
    sink = _Sink();
    container = ProviderContainer(
      overrides: [
        if (withKey) usageSinkProvider.overrideWithValue(sink),
        initialSettingsProvider.overrideWithValue(AppSettings(usageStats: answer)),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(
          home: UsageConsent(child: Scaffold(body: Text('casa'))),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('a build without a key asks nothing', (tester) async {
    await open(tester, withKey: false);
    expect(find.text('Continua'), findsNothing);
    container.read(usageProvider).searched();
    expect(sink.events, isEmpty);
  });

  testWidgets('nothing is sent before the answer, nor after a no', (tester) async {
    await open(tester);
    expect(find.text('Continua'), findsOneWidget);
    container.read(usageProvider).searched();
    expect(sink.enabled, everyElement(isFalse));

    expect(tester.widget<CheckboxListTile>(find.byType(CheckboxListTile)).value, isFalse);
    await tester.tap(find.text('Continua'));
    await tester.pumpAndSettle();
    container.read(usageProvider).seeked(SeekWith.disc);
    expect(container.read(settingsProvider).usageStats, isFalse);
    expect(find.text('Continua'), findsNothing);
    expect(sink.enabled, everyElement(isFalse));
    expect(sink.events, isEmpty);
  });

  testWidgets('a yes counts this opening; a later no stops at once', (tester) async {
    await open(tester);
    await tester.tap(find.byType(CheckboxListTile));
    await tester.pump();
    await tester.tap(find.text('Continua'));
    await tester.pumpAndSettle();
    expect(sink.enabled.last, isTrue);
    expect(sink.events.map((e) => e.$1), ['app_opened']);

    container.read(usageProvider).albumOpened(AlbumFrom.library);
    expect(sink.events.last.$2, {'from': 'library'});

    await container.read(settingsProvider.notifier).setUsageStats(false);
    await tester.pump();
    expect(sink.enabled.last, isFalse);
    container.read(usageProvider).searched();
    expect(sink.events, hasLength(2));
  });

  testWidgets('not asked again once answered', (tester) async {
    await open(tester, answer: true);
    expect(find.text('Continua'), findsNothing);
    expect(sink.events.single.$1, 'app_opened');
  });

  test('songs of the same album in a row', () {
    final run = AlbumRun();
    expect(
      [
        for (final s in [
          _song(1, 'A'),
          _song(2, 'A'),
          _song(3, 'B'),
          _song(4, null),
          _song(5, null),
        ])
          run.add(s),
      ],
      [1, 2, 1, 1, 1],
    );
  });
}
