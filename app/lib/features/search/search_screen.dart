import '../../widgets/sleeve.dart';

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/layout.dart';
import '../../core/format.dart';
import '../../core/strings.dart';
import '../../core/theme.dart';
import '../../data/db/database.dart';
import '../../data/remote/lp_api.dart';
import '../../data/remote/remote_models.dart';
import '../../providers.dart';
import '../../widgets/cover_art.dart';
import '../../widgets/empty_state.dart';
import '../../widgets/lp_logo.dart';
import '../../widgets/artist_picture.dart';
import '../../widgets/media_cards.dart';
import '../../widgets/record_card.dart';
import '../../widgets/song_actions.dart';
import '../../widgets/song_tile.dart';
import '../../data/repositories/playlists_repository.dart';
import '../home/recent_plays.dart';
import '../playlists/playlist_cover.dart';
import '../playlists/playlist_detail_screen.dart';
import '../downloads/download_flow.dart';
import '../downloads/download_manager.dart';
import '../downloads/downloads_screen.dart';
import '../library/album_actions.dart';
import '../library/album_screen.dart';
import '../library/library_logic.dart';
import '../player/player_controller.dart';
import '../settings/settings.dart';
import '../settings/settings_screen.dart';
import 'artist_screen.dart';
import 'remote_album_screen.dart';
import 'search_history.dart';
import 'search_logic.dart';
import '../../widgets/lp_icons.dart';
import '../wrapped/wrapped_screen.dart';
import '../usage/usage.dart';

enum SearchFilter {
  all('Tutto'),
  songs('Brani'),
  artists('Artisti'),
  albums('Album');

  const SearchFilter(this.label);
  final String label;
}

/// Unified search over the library (instant, offline) and, via the home
/// server, YouTube (songs) and the music catalog (artists, albums). Filters
/// narrow it down: "Tutto" shows a short preview of each kind.
class SearchScreen extends ConsumerStatefulWidget {
  const SearchScreen({super.key});

  @override
  ConsumerState<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends ConsumerState<SearchScreen> {
  // Short: the search starts soon after the last letter (Enter: at once).
  static const _debounce = Duration(milliseconds: 300);

  /// Previews in "Tutto"; the filters show everything.
  static const _previewSongs = 3;
  static const _previewYoutube = 5;

  // Online results: a few, the relevant ones (the last ones of longer
  // lists had little to do with the search).
  static const _onlineSongs = 10;
  static const _onlineAlbums = 10;
  static const _onlineArtists = 5;

  final _controller = TextEditingController();
  Timer? _timer;
  String _query = '';
  SearchFilter _filter = SearchFilter.all;

  /// Query of the last online search (null = none yet).
  String? _remoteQuery;
  List<RemoteResult> _songs = const [];

  /// Songs from every channel, not only verified and "Topic" ones.
  bool _allChannels = false;
  List<AlbumSummary> _albums = const [];
  List<ArtistSummary> _artists = const [];
  bool _loading = false;

  /// Artists and albums come from the music catalog, separately from the
  /// YouTube songs: they are fast and are shown as soon as they arrive.
  bool _catalogLoading = false;
  Object? _catalogError;
  Object? _error;
  int _requestId = 0;

  /// Results whose metadata is being resolved (before the download starts).
  final _resolving = <String>{};

  /// Results recognised as songs already in the library: locked.
  final _locked = <String>{};

  @override
  void initState() {
    super.initState();
    // Keep the library loaded from the start: the first letters typed are
    // matched against it to decide whether to go online.
    ref.listenManual(songsProvider, (_, _) {});
  }

  @override
  void dispose() {
    _timer?.cancel();
    _controller.dispose();
    super.dispose();
  }

  void _onChanged(String value) {
    setState(() => _query = value);
    _timer?.cancel();
    // Something in the library matches: show it at once and do not go
    // online by itself (Enter or "Cerca online" does). Otherwise search
    // online shortly after the last letter.
    if (value.trim().isEmpty || _matchesLibrary(value)) {
      _clearRemote();
      return;
    }
    _timer = Timer(_debounce, () => _searchRemote(value));
  }

  bool _matchesLibrary(String query) {
    final songs = ref.read(songsProvider).value ?? const <Song>[];
    return searchLocalAlbums(songs, query).isNotEmpty ||
        searchLocalArtists(songs, query).isNotEmpty ||
        searchLocal(songs, query).isNotEmpty;
  }

  /// Drops the online results (and any search still running).
  void _clearRemote() {
    _requestId++;
    setState(() {
      _songs = const [];
      _albums = const [];
      _artists = const [];
      _remoteQuery = null;
      _allChannels = false;
      _error = null;
      _loading = false;
      _catalogLoading = false;
      _catalogError = null;
    });
  }

  Future<void> _searchRemote(String value) async {
    _timer?.cancel();
    final q = value.trim();
    if (q.isEmpty || (q == _remoteQuery && _error == null)) return;
    final id = ++_requestId;
    setState(() {
      _remoteQuery = q;
      _allChannels = false;
      _loading = true;
      _error = null;
      _catalogLoading = true;
      _catalogError = null;
    });
    final api = ref.read(apiProvider);
    unawaited(_searchCatalog(api, q, id));
    try {
      final songs = await api.search(q, limit: _onlineSongs, officialOnly: true);
      if (!mounted || id != _requestId) return;
      setState(() {
        _songs = songs;
        _loading = false;
      });
    } catch (e) {
      if (!mounted || id != _requestId) return;
      setState(() {
        _songs = const [];
        _error = e;
        _loading = false;
      });
    }
  }

  /// The same search, also among re-uploads, lyric videos and fan channels
  /// (for songs the artist never put on YouTube).
  Future<void> _searchAllChannels() async {
    final q = _remoteQuery;
    if (q == null) return;
    setState(() {
      _allChannels = true;
      _loading = true;
      _error = null;
    });
    try {
      final songs = await ref.read(apiProvider).search(q, limit: _onlineSongs);
      if (!mounted || q != _remoteQuery || !_allChannels) return;
      setState(() {
        _songs = songs;
        _loading = false;
      });
    } catch (e) {
      if (!mounted || q != _remoteQuery || !_allChannels) return;
      setState(() {
        _error = e;
        _loading = false;
      });
    }
  }

  /// Albums and artists, each shown as soon as it arrives (they are faster
  /// than YouTube, and do not wait for each other).
  Future<void> _searchCatalog(LpApi api, String q, int id) async {
    Object? error;
    var pending = 2;
    void done() {
      if (--pending > 0 || !mounted || id != _requestId) return;
      setState(() {
        _catalogLoading = false;
        _catalogError = error;
      });
    }

    Future<void> load<T>(Future<List<T>> request, void Function(List<T>) show) async {
      try {
        final found = await request;
        if (mounted && id == _requestId) setState(() => show(found));
      } catch (e) {
        error ??= e;
        if (mounted && id == _requestId) setState(() => show(const []));
      }
      done();
    }

    await Future.wait([
      load(api.searchAlbums(q, limit: _onlineAlbums), (a) => _albums = a),
      load(api.searchArtists(q, limit: _onlineArtists), (a) => _artists = a),
    ]);
  }

  /// Why artists/albums from the catalog are missing, if they are.
  Widget? _catalogNotice({required bool spinner}) {
    if (_remoteQuery == null || _error != null) return null; // server issue shown below
    if (_catalogLoading) return spinner ? _spinner() : null;
    final error = _catalogError;
    if (error == null) return null;
    final outdated = error is ApiException && error.kind == ApiErrorKind.notFound;
    return _Notice(
      icon: outdated ? Icons.update_outlined : Icons.cloud_off_outlined,
      text: outdated
          ? 'Artisti e album online non disponibili: il server è una versione '
                'vecchia, riavvialo.'
          : 'Artisti e album online non disponibili. ${apiErrorMessage(error)}',
      actionLabel: 'Riprova',
      onAction: () {
        final api = ref.read(apiProvider);
        setState(() {
          _catalogLoading = true;
          _catalogError = null;
        });
        _searchCatalog(api, _remoteQuery!, _requestId);
      },
    );
  }

  Future<void> _download(RemoteResult r) async {
    _remember();
    setState(() => _resolving.add(r.videoId));
    try {
      final outcome = await downloadSearchResult(context, ref, r);
      if (outcome == DownloadOutcome.alreadyInLibrary && mounted) {
        setState(() => _locked.add(r.videoId));
      }
    } finally {
      if (mounted) setState(() => _resolving.remove(r.videoId));
    }
  }

  void _push(Widget page, {AlbumFrom from = AlbumFrom.search}) {
    _remember();
    if (page is AlbumScreen) ref.read(usageProvider).albumOpened(from);
    Navigator.of(context).push(
      page is AlbumScreen || page is RemoteAlbumScreen
          ? albumRoute(page)
          : MaterialPageRoute<void>(builder: (_) => page),
    );
  }

  /// Saves the current search in the history: called when the user commits
  /// to it (enter, or opening/playing/downloading a result), not while typing.
  void _remember() {
    final query = _query.trim();
    if (query.isEmpty) return;
    if (query != _counted) ref.read(usageProvider).searched();
    _counted = query;
    ref.read(searchHistoryProvider.notifier).add(_query);
  }

  /// The last search in the statistics: each one counts once.
  String? _counted;

  /// Runs a search from the history.
  void _searchAgain(String query) {
    _controller.text = query;
    _controller.selection = TextSelection.collapsed(offset: query.length);
    _onChanged(query);
    _remember();
    _searchRemote(query);
  }

  @override
  Widget build(BuildContext context) {
    final configured = ref.watch(settingsProvider.select((s) => s.isServerConfigured));
    // A tap on an empty spot closes the keyboard.
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onTap: () => FocusManager.instance.primaryFocus?.unfocus(),
      child: Scaffold(
        appBar: AppBar(
          title: const LpTitle('Home'),
          actions: const [DownloadsButton(), SizedBox(width: 4)],
        ),
        body: ReadableWidth(
          maxWidth: 1100,
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
                child: TextField(
                  controller: _controller,
                  textInputAction: TextInputAction.search,
                  onChanged: _onChanged,
                  onSubmitted: (value) {
                    _remember();
                    _searchRemote(value);
                  },
                  decoration: InputDecoration(
                    hintText: 'Brani, artisti, album…',
                    prefixIcon: const Padding(
                      padding: EdgeInsets.all(12),
                      child: LpIcon(LpGlyph.search, size: 22),
                    ),
                    suffixIcon: _query.isEmpty
                        ? null
                        : IconButton(
                            icon: const Icon(Icons.close_outlined),
                            onPressed: () {
                              _controller.clear();
                              _onChanged('');
                            },
                          ),
                  ),
                ),
              ),
              SizedBox(
                height: 48,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
                  children: [
                    for (final f in SearchFilter.values)
                      Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: ChoiceChip(
                          label: Text(f.label),
                          selected: _filter == f,
                          showCheckmark: false,
                          onSelected: (_) => setState(() => _filter = f),
                        ),
                      ),
                  ],
                ),
              ),
              Expanded(
                child: _query.trim().isEmpty && _hasHome()
                    ? _home()
                    : _query.trim().isEmpty
                    ? EmptyState(
                        iconWidget: const LpLogo(size: 72),
                        title: 'Cerca nella tua musica',
                        body: configured
                            ? 'E online: brani da YouTube, artisti e album dal catalogo.'
                            : 'Collega il tuo server per cercare anche online.',
                        action: configured
                            ? null
                            : OutlinedButton(
                                onPressed: () => _push(const SettingsScreen()),
                                child: const Text('Impostazioni'),
                              ),
                      )
                    : _results(context),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// Something to show before typing: recent plays or recent searches.
  bool _hasHome() =>
      _recentCards().isNotEmpty ||
      ref.watch(searchHistoryProvider).isNotEmpty ||
      ref.watch(wrappedProvider(DateTime.now().year)).value != null;

  /// The last albums and playlists played, with their cover. Deleted ones
  /// are skipped.
  List<Widget> _recentCards() {
    final songs = ref.watch(songsProvider).value ?? const <Song>[];
    final playlists = ref.watch(playlistsProvider).value ?? const <PlaylistSummary>[];
    final currentId = ref.watch(playerControllerProvider.select((q) => q.current?.item.id));
    final playing = ref.watch(playerStateProvider).value?.playing ?? false;
    final cards = <Widget>[];
    for (final play in ref.watch(recentPlaysProvider)) {
      if (cards.length == _recentShown) break;
      if (play.albumKey case final key?) {
        final album = findAlbum(songs, key);
        if (album == null || album.isLoose) continue;
        cards.add(
          RecordCard(
            key: ValueKey('recent-$key'),
            title: album.name,
            subtitle: album.artist,
            sleeve: Hero(
              tag: albumCoverTag(key),
              child: CoverArt(song: album.coverSong, size: 200),
            ),
            labelSong: album.coverSong,
            spinning: playing && album.songs.any((s) => s.id == currentId),
            onTap: () => _push(AlbumScreen(albumKey: key), from: AlbumFrom.home),
            onLongPress: () => showAlbumActions(context, ref, album),
          ),
        );
      } else if (play.playlistId case final id?) {
        final summary = playlists.where((p) => p.playlist.id == id).firstOrNull;
        if (summary == null) continue;
        cards.add(
          RecordCard(
            key: ValueKey('recent-playlist-$id'),
            title: summary.playlist.name,
            subtitle: 'Playlist',
            sleeve: PlaylistCover(playlist: summary.playlist, size: 200),
            labelSong: null,
            onTap: () => _push(PlaylistDetailScreen(playlistId: id)),
          ),
        );
      }
    }
    return cards;
  }

  static const _recentShown = 3;

  Widget _home() {
    final recent = _recentCards();
    final history = ref.watch(searchHistoryProvider);
    final notifier = ref.read(searchHistoryProvider.notifier);
    return ListView(
      padding: const EdgeInsets.only(bottom: 16),
      children: [
        // The year in music, once there is something to tell.
        const WrappedBanner(),
        if (recent.isNotEmpty) ...[
          const SectionHeader('Ascoltati di recente'),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (var i = 0; i < _recentShown; i++) ...[
                  if (i > 0) const SizedBox(width: 12),
                  Expanded(child: i < recent.length ? recent[i] : const SizedBox()),
                ],
              ],
            ),
          ),
        ],
        if (history.isNotEmpty) ...[
          SectionHeader(
            'Ricerche recenti',
            trailing: TextButton(onPressed: notifier.clear, child: const Text('Cancella')),
          ),
          for (final q in history)
            ListTile(
              leading: const Icon(Icons.history_outlined, color: LpColors.textSecondary),
              title: Text(q, maxLines: 1, overflow: TextOverflow.ellipsis),
              trailing: IconButton(
                tooltip: 'Rimuovi',
                icon: const Icon(Icons.close_outlined, size: 20),
                onPressed: () => notifier.remove(q),
              ),
              onTap: () => _searchAgain(q),
            ),
        ],
      ],
    );
  }

  Widget _results(BuildContext context) {
    final songs = ref.watch(songsProvider).value ?? const <Song>[];
    final all = _filter == SearchFilter.all;
    final children = <Widget>[];

    // -- artists --------------------------------------------------------------
    if (all || _filter == SearchFilter.artists) {
      final local = searchLocalArtists(songs, _query);
      final localKeys = {for (final a in local) normalizeForSearch(a.name)};
      final cards = <Widget>[
        for (final a in local)
          ArtistAvatar(
            name: a.name,
            subtitle: 'Nella libreria',
            image: ArtistPicture(
              name: a.name,
              size: 104,
              fallback: CoverArt(song: a.coverSong, size: 104),
            ),
            onTap: () => _push(ArtistScreen(name: a.name, artist: _matchArtist(a.name))),
          ),
        for (final a in _artists)
          if (!localKeys.contains(normalizeForSearch(a.name)))
            ArtistAvatar(
              name: a.name,
              subtitle: a.albumCount == null ? null : '${a.albumCount} uscite',
              image: ArtistPicture(
                name: a.name,
                size: 104,
                fallback: NetImage(a.pictureUrl, size: 104),
              ),
              onTap: () => _push(ArtistScreen(name: a.name, artist: a)),
            ),
      ];
      if (cards.isNotEmpty) {
        children
          ..add(const SectionHeader('Artisti'))
          ..add(all ? _row(cards.take(8).toList(), 172) : _grid(cards, 140, 0.8));
      }
    }

    // -- albums ---------------------------------------------------------------
    if (all || _filter == SearchFilter.albums) {
      final cards = _albumCards(songs, fill: !all);
      if (cards.isNotEmpty) {
        children
          ..add(const SectionHeader('Album'))
          ..add(all ? _row(cards.take(10).toList(), 196) : _grid(cards, 200, 0.78));
      }
    }

    final catalogNotice = _catalogNotice(spinner: !all);
    if (catalogNotice != null && (all || _filter != SearchFilter.songs)) {
      children.add(catalogNotice);
    }

    // -- songs ----------------------------------------------------------------
    if (all || _filter == SearchFilter.songs) {
      final local = searchLocal(songs, _query);
      final player = ref.read(playerControllerProvider.notifier);
      final shown = all ? local.take(_previewSongs).toList() : local;
      if (local.isNotEmpty) {
        children.add(
          SectionHeader(
            'Nella tua libreria',
            trailing: all && local.length > _previewSongs
                ? TextButton(
                    onPressed: () => setState(() => _filter = SearchFilter.songs),
                    child: Text('Tutti (${local.length})'),
                  )
                : null,
          ),
        );
        for (var i = 0; i < shown.length; i++) {
          children.add(
            SongTile(
              song: shown[i],
              onTap: () {
                _remember();
                player.playSongs(local, startIndex: i);
              },
              onMore: () => showSongActions(context, ref, shown[i]),
            ),
          );
        }
      }
      children.add(
        SectionHeader(
          'Brani su YouTube',
          trailing: all && _songs.length > _previewYoutube
              ? TextButton(
                  onPressed: () => setState(() => _filter = SearchFilter.songs),
                  child: const Text('Altri'),
                )
              : null,
        ),
      );
      children.addAll(_youtubeSection(songs, player, all ? _previewYoutube : null));
    } else if (_loading) {
      children.add(_spinner());
    } else if (_error != null) {
      children.add(_errorNotice());
    }

    if (children.isEmpty && !_catalogLoading) {
      return const EmptyState(icon: Icons.search_off_outlined, title: LpStrings.noResults);
    }
    return ListView(padding: const EdgeInsets.only(bottom: 16), children: children);
  }

  /// The catalog artist with exactly this name, if the online search found it.
  ArtistSummary? _matchArtist(String name) {
    final key = normalizeForSearch(name);
    return _artists.where((a) => normalizeForSearch(a.name) == key).firstOrNull;
  }

  String _catalogAlbumKey(AlbumSummary album) =>
      'id:${album.albumId}|name:${normalizeForSearch(album.name)}';

  /// Library albums first (they work offline), then catalog albums that are
  /// not in the library.
  List<Widget> _albumCards(List<Song> songs, {required bool fill}) {
    final local = searchLocalAlbums(songs, _query);
    final localKeys = {for (final a in local) a.key};
    final owned = {for (final a in groupAlbums(songs)) a.key};
    final width = fill ? null : 140.0;
    final catalogByKey = {for (final r in _albums) _catalogAlbumKey(r): r};
    return [
      // Library albums open from the device, at once; long press: the album
      // menu (play, queue, download the rest...).
      for (final a in local)
        AlbumCard(
          width: width,
          title: a.name,
          subtitle: [
            a.artist,
            if (catalogByKey[a.key] case final r? when isIncomplete(a, r.trackCount))
              'in parte scaricato'
            else
              'nella libreria',
          ].join(' · '),
          image: Hero(
            tag: albumCoverTag(a.key),
            child: CoverArt(song: a.coverSong, size: 200),
          ),
          onTap: () => _push(AlbumScreen(albumKey: a.key)),
          onLongPress: () => showAlbumActions(context, ref, a),
        ),
      for (final r in _albums)
        if (!localKeys.contains(_catalogAlbumKey(r)))
          AlbumCard(
            width: width,
            title: r.name,
            subtitle: [
              r.artist,
              if (owned.contains(_catalogAlbumKey(r))) 'in parte scaricato' else r.kindLabel,
            ].join(' · '),
            image: Hero(tag: 'remote-cover-${r.albumId}', child: NetImage(r.artworkUrl, size: 200)),
            onTap: () => _push(RemoteAlbumScreen(summary: r)),
          ),
    ];
  }

  List<Widget> _youtubeSection(List<Song> library, PlayerController player, int? limit) {
    if (_loading) return [_spinner()];
    if (_error != null) return [_errorNotice()];
    if (_remoteQuery == null) {
      return [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
          child: Align(
            alignment: Alignment.centerLeft,
            child: OutlinedButton.icon(
              onPressed: () {
                _remember();
                _searchRemote(_query);
              },
              icon: const Icon(Icons.travel_explore_outlined),
              label: const Text('Cerca anche online'),
            ),
          ),
        ),
      ];
    }
    if (_songs.isEmpty) {
      return [
        _Notice(
          icon: Icons.search_off_outlined,
          text: _allChannels ? LpStrings.noResults : 'Nessun brano dai canali ufficiali',
        ),
        if (!_allChannels) _otherChannelsButton(),
      ];
    }
    final byYoutubeId = {
      for (final s in library)
        if (s.youtubeId != null) s.youtubeId!: s,
    };
    final results = limit == null ? _songs : _songs.take(limit);
    return [
      for (final r in results)
        _RemoteTile(
          result: r,
          librarySong: byYoutubeId[r.videoId],
          resolving: _resolving.contains(r.videoId),
          locked: _locked.contains(r.videoId),
          onDownload: () => _download(r),
          onPlay: (song) {
            _remember();
            player.playSongs([song]);
          },
        ),
      if (!_allChannels) _otherChannelsButton(),
    ];
  }

  /// At the bottom of the songs: only official channels are searched at
  /// first; this looks everywhere else too.
  Widget _otherChannelsButton() => Padding(
    padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'Non hai trovato quello che cerchi?',
          style: TextStyle(color: LpColors.textSecondary),
        ),
        const SizedBox(height: 6),
        OutlinedButton.icon(
          onPressed: _searchAllChannels,
          icon: const Icon(Icons.manage_search_outlined),
          label: const Text('Cerca anche nei canali non verificati'),
        ),
      ],
    ),
  );

  Widget _spinner() => const Padding(
    padding: EdgeInsets.all(24),
    child: Center(child: CircularProgressIndicator()),
  );

  Widget _errorNotice() {
    final error = _error!;
    final notConfigured = error is ApiException && error.kind == ApiErrorKind.notConfigured;
    return _Notice(
      icon: notConfigured ? Icons.dns_outlined : Icons.cloud_off_outlined,
      text: apiErrorMessage(error),
      actionLabel: notConfigured ? 'Impostazioni' : 'Riprova',
      onAction: notConfigured ? () => _push(const SettingsScreen()) : () => _searchRemote(_query),
    );
  }

  static Widget _row(List<Widget> children, double height) =>
      HorizontalScroller(height: height, children: children);

  static Widget _grid(List<Widget> children, double maxExtent, double aspect) => GridView.builder(
    shrinkWrap: true,
    physics: const NeverScrollableScrollPhysics(),
    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
    gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
      maxCrossAxisExtent: maxExtent,
      mainAxisSpacing: 16,
      crossAxisSpacing: 16,
      childAspectRatio: aspect,
    ),
    itemCount: children.length,
    itemBuilder: (_, i) => children[i],
  );
}

class _RemoteTile extends ConsumerWidget {
  const _RemoteTile({
    required this.result,
    required this.librarySong,
    required this.resolving,
    required this.locked,
    required this.onDownload,
    required this.onPlay,
  });

  final RemoteResult result;
  final Song? librarySong;
  final bool resolving;
  final bool locked;
  final VoidCallback onDownload;
  final ValueChanged<Song> onPlay;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final job = ref.watch(
      downloadManagerProvider.select((jobs) => DownloadManager.jobCovering(jobs, result.videoId)),
    );
    final song = librarySong;
    final busy = resolving || (job != null && job.isActive);

    Widget trailing;
    if (song != null) {
      trailing = const Padding(
        padding: EdgeInsets.all(12),
        child: Icon(Icons.offline_pin_outlined, color: LpColors.success),
      );
    } else if (locked) {
      trailing = const Padding(
        padding: EdgeInsets.all(12),
        child: Icon(Icons.lock_outline, color: LpColors.textSecondary),
      );
    } else if (busy) {
      trailing = Padding(
        padding: const EdgeInsets.all(14),
        child: SizedBox.square(
          dimension: 20,
          child: CircularProgressIndicator(strokeWidth: 2, value: job?.progress),
        ),
      );
    } else {
      trailing = IconButton(
        tooltip: 'Scarica',
        icon: Icon(
          job?.status == DownloadStatus.failed ? Icons.refresh_outlined : Icons.download_outlined,
        ),
        onPressed: onDownload,
      );
    }

    final duration = result.durationSec == null ? null : Duration(seconds: result.durationSec!);
    return ListTile(
      onTap: song != null ? () => onPlay(song) : (busy || locked ? null : onDownload),
      leading: ClipRect(
        child: SizedBox(width: 64, height: 48, child: NetImage(result.thumbnailUrl)),
      ),
      title: Text(result.title, maxLines: 2, overflow: TextOverflow.ellipsis),
      subtitle: Text(
        song != null
            ? LpStrings.downloadDone
            : locked
            ? 'Brano già scaricato'
            : '${result.channel} · ${formatDuration(duration)}',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      trailing: trailing,
    );
  }
}

class _Notice extends StatelessWidget {
  const _Notice({required this.icon, required this.text, this.actionLabel, this.onAction});
  final IconData icon;
  final String text;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
    child: Row(
      children: [
        Icon(icon, color: LpColors.textSecondary, size: 20),
        const SizedBox(width: 12),
        Expanded(
          child: Text(text, style: const TextStyle(color: LpColors.textSecondary)),
        ),
        if (actionLabel != null) TextButton(onPressed: onAction, child: Text(actionLabel!)),
      ],
    ),
  );
}
