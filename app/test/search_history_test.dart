import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liveplayer/features/search/search_history.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('newest first, no duplicates, no half-typed prefixes, capped', () {
    var h = <String>[];
    h = addToHistory(h, 'sfera ebbasta');
    h = addToHistory(h, 'lazz');
    h = addToHistory(h, 'Lazza ');
    expect(h, ['Lazza', 'sfera ebbasta']); // "lazz" completed by "Lazza"
    h = addToHistory(h, 'SFERA EBBASTA');
    expect(h, ['SFERA EBBASTA', 'Lazza']);
    expect(addToHistory(h, '   '), h);
    final many = [for (var i = 0; i < 30; i++) 'q$i']
        .fold(<String>[], (l, q) => addToHistory(l, q));
    expect(many.length, 20);
    expect(many.first, 'q29');
  });

  test('history is saved on the device and can be cleared', () async {
    SharedPreferences.setMockInitialValues({});
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final history = container.read(searchHistoryProvider.notifier);
    history
      ..add('anna')
      ..add('geolier');
    expect(container.read(searchHistoryProvider), ['geolier', 'anna']);
    await Future<void>.delayed(Duration.zero);

    // A new app start reads it back.
    final again = ProviderContainer();
    addTearDown(again.dispose);
    again.read(searchHistoryProvider);
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(again.read(searchHistoryProvider), ['geolier', 'anna']);

    again.read(searchHistoryProvider.notifier).remove('anna');
    expect(again.read(searchHistoryProvider), ['geolier']);
    again.read(searchHistoryProvider.notifier).clear();
    expect(again.read(searchHistoryProvider), isEmpty);
  });
}
