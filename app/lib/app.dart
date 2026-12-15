import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'core/layout.dart';
import 'core/theme.dart';
import 'data/db/database.dart' show Song;
import 'features/downloads/audio_repair.dart';
import 'features/downloads/download_manager.dart';
import 'features/library/artist_credits_refresh.dart';
import 'features/library/library_screen.dart';
import 'features/player/lyrics.dart' show prefetchLyrics;
import 'features/player/mini_player.dart';
import 'features/player/player_controller.dart';
import 'features/player/windows_media.dart';
import 'features/playlists/playlists_screen.dart';
import 'features/releases/release_prompt.dart';
import 'features/releases/releases.dart';
import 'features/search/search_screen.dart';
import 'features/siri/siri_bridge.dart';
import 'features/sync/sync_engine.dart';
import 'features/server/local_server.dart';
import 'features/settings/settings.dart';
import 'features/usage/usage_consent.dart';
import 'providers.dart';
import 'widgets/lp_icons.dart';

/// The navigator of the tab on screen (Home, Libreria, Playlist), for pages
/// opened from over the tabs (the player opening an album).
NavigatorState? Function()? currentTabNavigator;

/// The last click or touch on the window (global position), and when.
({Offset at, DateTime time})? lastPointerDown;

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
      // Where the last click or touch was: the boxes on a computer grow
      // from there (the button that opened them).
      builder: (context, child) => Listener(
        behavior: HitTestBehavior.translucent,
        onPointerDown: (e) => lastPointerDown = (at: e.position, time: DateTime.now()),
        child: child,
      ),
    );
  }
}

/// Tabs (Home / Libreria / Playlist) with the mini-player above the tab bar.
/// Each tab has its own navigator, so the mini-player stays visible while
/// browsing into a playlist. In a wide window (a computer) the tabs move to a
/// rail on the left and the mini-player becomes a full player bar.
class HomeShell extends ConsumerStatefulWidget {
  const HomeShell({super.key});

  @override
  ConsumerState<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends ConsumerState<HomeShell> {
  int _index = 1; // Library first
  final _navigatorKeys = List.generate(3, (_) => GlobalKey<NavigatorState>());

  /// One per tab: without it a nested Navigator flies no Hero (the album
  /// cover from the library to the album page). MaterialApp only gives one
  /// to the root Navigator.
  final _heroControllers = List.generate(3, (_) => MaterialApp.createMaterialHeroController());

  static const _tabs = <Widget>[SearchScreen(), LibraryScreen(), PlaylistsScreen()];

  @override
  void initState() {
    super.initState();
    HardwareKeyboard.instance.addHandler(_onKey);
    currentTabNavigator = () => _navigatorKeys[_index].currentState;
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_onKey);
    currentTabNavigator = null;
    super.dispose();
  }

  void _refreshCredits(List<Song>? songs) {
    if (songs == null || !ref.read(settingsProvider).isServerConfigured) return;
    unawaited(
      refreshArtistCredits(
        api: ref.read(apiProvider),
        paths: ref.read(appPathsProvider),
        repository: ref.read(songsRepositoryProvider),
        songs: songs,
      ),
    );
  }

  /// Keyboard shortcuts (computer): Space plays or pauses, Ctrl+→ and Ctrl+←
  /// change song. Ignored while typing in a text field.
  bool _onKey(KeyEvent event) {
    if (event is KeyUpEvent) return false;
    final focused = FocusManager.instance.primaryFocus?.context;
    if (focused != null &&
        (focused.widget is EditableText ||
            focused.findAncestorWidgetOfExactType<EditableText>() != null)) {
      return false;
    }
    final controller = ref.read(playerControllerProvider.notifier);
    final key = event.logicalKey;
    final ctrl = HardwareKeyboard.instance.isControlPressed;
    if (key == LogicalKeyboardKey.space && event is KeyDownEvent && !ctrl) {
      controller.togglePlay();
      return true;
    }
    if (ctrl && key == LogicalKeyboardKey.arrowRight) {
      controller.next();
      return true;
    }
    if (ctrl && key == LogicalKeyboardKey.arrowLeft) {
      controller.previous();
      return true;
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    // Siri commands (iPhone only; nothing elsewhere).
    ref.watch(siriBridgeProvider);
    // Windows' media controls (lock screen, media keys).
    ref.watch(windowsMediaProvider);
    // Lyrics (computer player): fetched as a song starts, and the next one,
    // so the player opens with them already there.
    if (Platform.isWindows || Platform.isMacOS || Platform.isLinux) {
      ref.listen(
        playerControllerProvider.select((q) {
          final i = q.currentIndex;
          return (q.current?.item, i + 1 < q.entries.length ? q.entries[i + 1].item : null);
        }),
        (_, songs) {
          for (final song in [songs.$1, songs.$2]) {
            if (song != null) prefetchLyrics(ref, song);
          }
        },
      );
    }
    // Keep queued song objects fresh when the library changes (e.g. edits).
    ref.listen(songsProvider, (_, next) {
      final songs = next.value;
      if (songs != null) {
        ref.read(playerControllerProvider.notifier).refreshSongs(songs);
        _refreshCredits(songs);
      }
    });
    ref.listen(settingsProvider, (_, settings) {
      if (settings.isServerConfigured) _refreshCredits(ref.read(songsProvider).value);
    });
    // Library sync with the other devices of the account (kept alive here).
    if (ref.read(syncAutoStartProvider)) {
      ref.listen(syncEngineProvider, (_, _) {});
      // Re-download songs saved as fragmented m4a (wrong length on iOS).
      ref.listen(audioRepairProvider, (_, _) {});
      // The download queue of the last launch goes on.
      ref.listen(downloadManagerProvider, (_, _) {});
      ref.listen(localServerProvider, (_, _) {});
      ref.listen(newReleasesProvider, (_, _) {});
    }

    final wide = isWideLayout(context);
    final pages = IndexedStack(
      index: _index,
      children: [
        for (var i = 0; i < _tabs.length; i++)
          Navigator(
            key: _navigatorKeys[i],
            observers: [_heroControllers[i]],
            onGenerateRoute: (_) => MaterialPageRoute<void>(builder: (_) => _tabs[i]),
          ),
      ],
    );

    final shell = PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        final nav = _navigatorKeys[_index].currentState;
        if (nav != null && nav.canPop()) nav.pop();
      },
      child: wide
          ? Scaffold(
              body: Row(
                children: [
                  NavigationRail(
                    selectedIndex: _index,
                    onDestinationSelected: _select,
                    labelType: NavigationRailLabelType.all,
                    backgroundColor: LpColors.background,
                    // Each page has the logo in its title already.
                    leading: const SizedBox(height: 12),
                    destinations: const [
                      NavigationRailDestination(icon: LpIcon(LpGlyph.home), label: Text('Home')),
                      NavigationRailDestination(
                        icon: LpIcon(LpGlyph.library),
                        label: Text('Libreria'),
                      ),
                      NavigationRailDestination(
                        icon: LpIcon(LpGlyph.playlists),
                        label: Text('Playlist'),
                      ),
                    ],
                  ),
                  const VerticalDivider(width: 1),
                  Expanded(child: pages),
                ],
              ),
              bottomNavigationBar: const DesktopPlayerBar(),
            )
          : Scaffold(
              body: pages,
              bottomNavigationBar: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const MiniPlayer(),
                  NavigationBar(
                    selectedIndex: _index,
                    onDestinationSelected: _select,
                    destinations: const [
                      NavigationDestination(icon: LpIcon(LpGlyph.home), label: 'Home'),
                      NavigationDestination(icon: LpIcon(LpGlyph.library), label: 'Libreria'),
                      NavigationDestination(icon: LpIcon(LpGlyph.playlists), label: 'Playlist'),
                    ],
                  ),
                ],
              ),
            ),
    );
    return UsageConsent(child: ReleasePrompt(child: shell));
  }

  void _select(int i) {
    if (i == _index) {
      // Tapping the active tab goes back to its root.
      _navigatorKeys[i].currentState?.popUntil((r) => r.isFirst);
    } else {
      setState(() => _index = i);
    }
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
