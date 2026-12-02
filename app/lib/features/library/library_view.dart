import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'library_logic.dart';

enum LibraryTab { albums, singles }

/// How the library is shown: which tab, and the order of albums and singles.
/// Kept on the device between launches.
class LibraryView {
  const LibraryView({
    this.tab = LibraryTab.albums,
    this.albumSort = AlbumSort.recent,
    this.singleSort = SongSort.recent,
  });

  final LibraryTab tab;
  final AlbumSort albumSort;
  final SongSort singleSort;

  LibraryView copyWith({LibraryTab? tab, AlbumSort? albumSort, SongSort? singleSort}) =>
      LibraryView(
        tab: tab ?? this.tab,
        albumSort: albumSort ?? this.albumSort,
        singleSort: singleSort ?? this.singleSort,
      );
}

final libraryViewProvider = NotifierProvider<LibraryViewController, LibraryView>(
  LibraryViewController.new,
);

class LibraryViewController extends Notifier<LibraryView> {
  static const _tabKey = 'library.tab';
  static const _albumSortKey = 'library.albumSort';
  static const _singleSortKey = 'library.singleSort';

  @override
  LibraryView build() {
    _load();
    return const LibraryView();
  }

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      String? get(String key) => prefs.getString(key);
      state = LibraryView(
        tab: LibraryTab.values.where((v) => v.name == get(_tabKey)).firstOrNull ?? state.tab,
        albumSort: AlbumSort.parse(get(_albumSortKey)),
        singleSort:
            SongSort.values.where((v) => v.name == get(_singleSortKey)).firstOrNull ??
            SongSort.recent,
      );
    } catch (_) {
      // No saved choice (or no storage, as in tests): the defaults.
    }
  }

  Future<void> _save(String key, String value) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(key, value);
    } catch (_) {}
  }

  void setTab(LibraryTab tab) {
    state = state.copyWith(tab: tab);
    _save(_tabKey, tab.name);
  }

  void setAlbumSort(AlbumSort sort) {
    state = state.copyWith(albumSort: sort);
    _save(_albumSortKey, sort.name);
  }

  void setSingleSort(SongSort sort) {
    state = state.copyWith(singleSort: sort);
    _save(_singleSortKey, sort.name);
  }
}
