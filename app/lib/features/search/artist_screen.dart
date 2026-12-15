import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/layout.dart';
import '../../core/theme.dart';
import '../../data/db/database.dart';
import '../../data/remote/remote_models.dart';
import '../../providers.dart';
import '../../widgets/cover_art.dart';
import '../../widgets/artist_picture.dart';
import '../../widgets/media_cards.dart';
import '../downloads/download_flow.dart';
import '../downloads/downloads_screen.dart';
import '../library/album_actions.dart';
import '../library/album_screen.dart';
import '../library/library_logic.dart';
import '../player/player_controller.dart';
import '../releases/favorite_artists_screen.dart';
import '../settings/settings.dart';
import 'remote_album_screen.dart';
import 'search_logic.dart';
import '../../widgets/lp_icons.dart';
import '../usage/usage.dart';

/// An artist: what is in the library, then the whole discography from the
/// catalog (albums, EPs, singles). Works offline with the library part only.
class ArtistScreen extends ConsumerStatefulWidget {
  const ArtistScreen({super.key, required this.name, this.artist});

  final String name;

  /// From an online search; when null the catalog is searched by [name].
  final ArtistSummary? artist;

  @override
  ConsumerState<ArtistScreen> createState() => _ArtistScreenState();
}

class _ArtistScreenState extends ConsumerState<ArtistScreen> {
  ArtistSummary? _artist;
  List<AlbumSummary>? _albums;
  Object? _error;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _artist = widget.artist;
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final api = ref.read(apiProvider);
      var artist = _artist;
      if (artist == null) {
        final wanted = normalizeForSearch(widget.name);
        final found = await api.searchArtists(widget.name, limit: 5);
        artist = found.where((a) => normalizeForSearch(a.name) == wanted).firstOrNull;
      }
      final albums = artist == null
          ? const <AlbumSummary>[]
          : await api.artistAlbums(artist.artistId);
      if (!mounted) return;
      setState(() {
        _artist = artist;
        _albums = albums;
        _loading = false;
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = e;
          _loading = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final songs = ref.watch(songsProvider).value ?? const <Song>[];
    final key = normalizeForSearch(widget.name);
    final mine = [
      for (final s in songs)
        if (creditedArtists(s.artist).any((a) => normalizeForSearch(a) == key)) s,
    ];
    final myAlbums = groupAlbums(mine);
    final myAlbumsByKey = {for (final a in myAlbums) a.key: a};
    final player = ref.read(playerControllerProvider.notifier);
    final ordered = sortSongs(mine, SongSort.recent);

    final online = _albums ?? const <AlbumSummary>[];
    List<AlbumSummary> ofKind(bool Function(String?) test) => [
      for (final a in online)
        if (test(a.recordType)) a,
    ];
    final sections = <(String, List<AlbumSummary>)>[
      ('Album', ofKind((t) => t == 'album' || t == 'compile' || t == null)),
      ('EP', ofKind((t) => t == 'ep')),
      ('Singoli', ofKind((t) => t == 'single')),
    ];

    // The YouTube channel avatar; until it arrives (or offline) the catalog
    // picture, then the cover of a song in the library.
    Widget fallback;
    if (_artist?.pictureUrl != null) {
      fallback = NetImage(_artist!.pictureUrl, size: 160);
    } else if (mine.isNotEmpty) {
      fallback = CoverArt(song: ArtistGroup(widget.name, mine).coverSong, size: 160);
    } else {
      fallback = const NetImage(null, size: 160);
    }
    final picture = ArtistPicture(name: widget.name, size: 160, fallback: fallback);

    return Scaffold(
      appBar: AppBar(
        actions: [
          FavoriteArtistButton(name: widget.name, artist: _artist),
          const DownloadsButton(),
          const SizedBox(width: 4),
        ],
      ),
      body: ReadableWidth(
        maxWidth: 1100,
        child: ListView(
          padding: const EdgeInsets.only(bottom: 24),
          children: [
            Center(
              child: ClipOval(child: SizedBox.square(dimension: 160, child: picture)),
            ),
            const SizedBox(height: 12),
            Text(
              widget.name,
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontFamily: LpFonts.display,
                fontSize: 24,
                fontWeight: FontWeight.w700,
              ),
            ),
            if (mine.isNotEmpty) ...[
              const SizedBox(height: 4),
              Text(
                mine.length == 1
                    ? '1 brano nella tua libreria'
                    : '${mine.length} brani nella tua libreria',
                textAlign: TextAlign.center,
                style: const TextStyle(color: LpColors.textSecondary),
              ),
              const SizedBox(height: 12),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  FilledButton.icon(
                    onPressed: () => player.playSongs(ordered, shuffle: false),
                    icon: const LpIcon(LpGlyph.play),
                    label: const Text('Riproduci'),
                  ),
                  const SizedBox(width: 12),
                  OutlinedButton.icon(
                    onPressed: () => player.playSongs(
                      ordered,
                      startIndex: DateTime.now().microsecond % ordered.length,
                      shuffle: true,
                    ),
                    icon: const LpIcon(LpGlyph.shuffle),
                    label: const Text('Casuale'),
                  ),
                ],
              ),
            ],
            if (myAlbums.isNotEmpty) ...[
              const SectionHeader('Nella tua libreria'),
              _row([
                for (final a in myAlbums)
                  AlbumCard(
                    title: a.name,
                    subtitle: [
                      if (a.year != null) '${a.year}',
                      '${a.songs.length} brani',
                    ].join(' · '),
                    image: CoverArt(song: a.coverSong, size: 140),
                    onTap: () => _push(AlbumScreen(albumKey: a.key)),
                    onLongPress: () => showAlbumActions(context, ref, a),
                  ),
              ]),
            ],
            if (_loading)
              const Padding(
                padding: EdgeInsets.all(24),
                child: Center(child: CircularProgressIndicator()),
              )
            else if (_error != null)
              Padding(
                padding: const EdgeInsets.all(16),
                child: Row(
                  children: [
                    const Icon(Icons.cloud_off_outlined, color: LpColors.textSecondary, size: 20),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        apiErrorMessage(_error!),
                        style: const TextStyle(color: LpColors.textSecondary),
                      ),
                    ),
                    TextButton(onPressed: _load, child: const Text('Riprova')),
                  ],
                ),
              )
            else
              for (final (title, albums) in sections)
                if (albums.isNotEmpty) ...[
                  SectionHeader(title),
                  _row([
                    for (final a in albums)
                      AlbumCard(
                        title: a.name,
                        subtitle: [
                          if (a.year != null) '${a.year}',
                          if (myAlbumsByKey['id:${a.albumId}'] case final mine?)
                            isIncomplete(mine, a.trackCount) ? 'in parte' : 'scaricato',
                        ].join(' · '),
                        image: NetImage(a.artworkUrl, size: 140),
                        onTap: () => _push(switch (myAlbumsByKey['id:${a.albumId}']) {
                          final mine? when !isIncomplete(mine, a.trackCount) => AlbumScreen(
                            albumKey: mine.key,
                          ),
                          _ => RemoteAlbumScreen(summary: a),
                        }),
                        onLongPress: switch (myAlbumsByKey['id:${a.albumId}']) {
                          final mine? => () => showAlbumActions(context, ref, mine),
                          _ => null,
                        },
                      ),
                  ]),
                ],
          ],
        ),
      ),
    );
  }

  void _push(Widget page) {
    if (page is AlbumScreen) ref.read(usageProvider).albumOpened(AlbumFrom.artist);
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));
  }

  static Widget _row(List<Widget> children) => HorizontalScroller(height: 196, children: children);
}
