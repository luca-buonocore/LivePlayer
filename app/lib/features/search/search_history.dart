import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'search_logic.dart';

/// Newest first. [query] goes to the top; the same search written
/// differently ("Lazza" / "lazza ") and shorter searches it completes
/// ("lazz" → "lazza") are dropped. At most [max] entries.
/// How many recent searches are kept.
const historyLimit = 5;

List<String> addToHistory(List<String> history, String query, {int max = historyLimit}) {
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
  static const _updatedKey = 'search.history.updatedAt';

  /// Time of the last change (ms since epoch), for the sync between devices.
  int updatedAt = 0;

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
    final prefs = await _prefs();
    final saved = prefs?.getStringList(_key);
    if (saved != null && ref.mounted && state.isEmpty) {
      state = saved.take(historyLimit).toList();
      updatedAt = prefs?.getInt(_updatedKey) ?? 0;
    }
  }

  Future<void> _save({int? at}) async {
    updatedAt = at ?? DateTime.now().millisecondsSinceEpoch;
    final prefs = await _prefs();
    await prefs?.setStringList(_key, state);
    await prefs?.setInt(_updatedKey, updatedAt);
  }

  /// The history as changed on another device at [at] (ms).
  void applyRemote(List<String> items, int at) {
    if (at <= updatedAt) return;
    state = List.unmodifiable(items.take(historyLimit));
    _save(at: at);
  }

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
