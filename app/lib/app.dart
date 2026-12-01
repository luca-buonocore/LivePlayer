import 'package:material_ui/material_ui.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'core/theme.dart';
import 'features/downloads/audio_repair.dart';
import 'features/library/library_screen.dart';
import 'features/player/mini_player.dart';
import 'features/player/player_controller.dart';
import 'features/playlists/playlists_screen.dart';
import 'features/search/search_screen.dart';
import 'features/sync/sync_engine.dart';
import 'providers.dart';

class LivePlayerApp extends StatelessWidget {
  const LivePlayerApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'LivePlayer',
      debugShowCheckedModeBanner: false,
      theme: buildTheme(),
      darkTheme: buildTheme(),
      themeMode: ThemeMode.dark,
      scrollBehavior: const LpScrollBehavior(),
      home: const HomeShell(),
    );
  }
}

/// Tabs (Cerca / Libreria / Playlist) with the mini-player above the tab bar.
/// Each tab has its own navigator, so the mini-player stays visible while
/// browsing into a playlist.
class HomeShell extends ConsumerStatefulWidget {
  const HomeShell({super.key});

  @override
  ConsumerState<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends ConsumerState<HomeShell> {
  int _index = 1; // Library first
  final _navigatorKeys = List.generate(3, (_) => GlobalKey<NavigatorState>());

  static const _tabs = <Widget>[SearchScreen(), LibraryScreen(), PlaylistsScreen()];

  @override
  Widget build(BuildContext context) {
    // Keep queued song objects fresh when the library changes (e.g. edits).
    ref.listen(songsProvider, (_, next) {
      final songs = next.value;
      if (songs != null) ref.read(playerControllerProvider.notifier).refreshSongs(songs);
    });
    // Library sync with the other devices of the account (kept alive here).
    if (ref.read(syncAutoStartProvider)) {
      ref.listen(syncEngineProvider, (_, _) {});
      // Re-download songs saved as fragmented m4a (wrong length on iOS).
      ref.listen(audioRepairProvider, (_, _) {});
    }

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        final nav = _navigatorKeys[_index].currentState;
        if (nav != null && nav.canPop()) nav.pop();
      },
      child: Scaffold(
        body: IndexedStack(
          index: _index,
          children: [
            for (var i = 0; i < _tabs.length; i++)
              Navigator(
                key: _navigatorKeys[i],
                onGenerateRoute: (_) => MaterialPageRoute<void>(builder: (_) => _tabs[i]),
              ),
          ],
        ),
        bottomNavigationBar: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const MiniPlayer(),
            NavigationBar(
              selectedIndex: _index,
              onDestinationSelected: (i) {
                if (i == _index) {
                  // Tapping the active tab goes back to its root.
                  _navigatorKeys[i].currentState?.popUntil((r) => r.isFirst);
                } else {
                  setState(() => _index = i);
                }
              },
              destinations: const [
                NavigationDestination(
                  icon: Icon(Icons.search_outlined),
                  selectedIcon: Icon(Icons.search_outlined),
                  label: 'Cerca',
                ),
                NavigationDestination(
                  icon: Icon(Icons.library_music_outlined),
                  selectedIcon: Icon(Icons.library_music_outlined),
                  label: 'Libreria',
                ),
                NavigationDestination(
                  icon: Icon(Icons.queue_music_outlined),
                  selectedIcon: Icon(Icons.queue_music_outlined),
                  label: 'Playlist',
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// Lets lists be dragged with the mouse too (desktop), not only by touch.
class LpScrollBehavior extends MaterialScrollBehavior {
  const LpScrollBehavior();

  @override
  Set<PointerDeviceKind> get dragDevices => {
    PointerDeviceKind.touch,
    PointerDeviceKind.mouse,
    PointerDeviceKind.trackpad,
    PointerDeviceKind.stylus,
  };
}
