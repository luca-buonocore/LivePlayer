import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'search_logic.dart';

/// Newest first. [query] goes to the top; the same search written
/// differently ("Lazza" / "lazza ") and shorter searches it completes
/// ("lazz" → "lazza") are dropped. At most [max] entries.
List<String> addToHistory(List<String> history, String query, {int max = 20}) {
  final q = query.trim();
  final key = normalizeForSearch(q);
  if (key.isEmpty) return history;
  return [
    q,
    ...history.where((h) {
      final k = normalizeForSearch(h);
      return k.isNotEmpty && k != key && !key.startsWith(k);
    }),
  ].take(max).toList();
}

final searchHistoryProvider = NotifierProvider<SearchHistory, List<String>>(SearchHistory.new);

/// Recent searches, saved on the device.
class SearchHistory extends Notifier<List<String>> {
  static const _key = 'search.history';

  @override
  List<String> build() {
    _load();
    return const [];
  }

  Future<SharedPreferences?> _prefs() async {
    try {
      return await SharedPreferences.getInstance();
    } catch (e) {
      debugPrint('Search history not available: $e'); // e.g. tests
      return null;
    }
  }

  Future<void> _load() async {
    final saved = (await _prefs())?.getStringList(_key);
    if (saved != null && ref.mounted && state.isEmpty) state = saved;
  }

  Future<void> _save() async => (await _prefs())?.setStringList(_key, state);

  void add(String query) {
    final next = addToHistory(state, query);
    if (listEquals(next, state)) return;
    state = next;
    _save();
  }

  void remove(String query) {
    state = [
      for (final h in state)
        if (h != query) h,
    ];
    _save();
  }

  void clear() {
    state = const [];
    _save();
  }
}
