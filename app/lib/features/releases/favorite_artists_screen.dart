import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/layout.dart';
import '../../core/theme.dart';
import '../../data/db/database.dart';
import '../../data/remote/lp_api.dart';
import '../../data/remote/remote_models.dart';
import '../../providers.dart';
import '../../widgets/artist_picture.dart';
import '../../widgets/cover_art.dart';
import '../../widgets/dialogs.dart';
import '../../widgets/lp_icons.dart';
import '../../widgets/media_cards.dart';
import '../downloads/download_flow.dart';
import '../library/library_logic.dart';
import '../search/search_logic.dart';
import 'releases.dart';

/// The heart of an artist: its new releases are asked about.
class FavoriteArtistButton extends ConsumerStatefulWidget {
  const FavoriteArtistButton({super.key, required this.name, this.artist});

  final String name;

  /// From the catalog, when already known.
  final ArtistSummary? artist;

  @override
  ConsumerState<FavoriteArtistButton> createState() => _FavoriteArtistButtonState();
}

class _FavoriteArtistButtonState extends ConsumerState<FavoriteArtistButton> {
  bool _busy = false;

  Future<void> _toggle() async {
    unawaited(HapticFeedback.lightImpact());
    setState(() => _busy = true);
    try {
      await ref.read(favoriteArtistsProvider.notifier).toggle(widget.name, artist: widget.artist);
    } on ApiException catch (e) {
      if (mounted) {
        showSnack(
          context,
          e.kind == ApiErrorKind.notFound
              ? '${widget.name} non è nel catalogo.'
              : apiErrorMessage(e),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final key = normalizeForSearch(widget.name);
    final favorite = (ref.watch(favoriteArtistsProvider).value ?? const []).any(
      (a) => normalizeForSearch(a.name) == key,
    );
    return IconButton(
      tooltip: favorite ? 'Togli dagli artisti preferiti' : 'Aggiungi agli artisti preferiti',
      onPressed: _busy ? null : _toggle,
      icon: LpIcon(favorite ? LpGlyph.liked : LpGlyph.like),
    );
  }
}

/// The favourite artists first, then the others of the library, the ones
/// with more songs first.
class FavoriteArtistsScreen extends ConsumerStatefulWidget {
  const FavoriteArtistsScreen({super.key});

  @override
  ConsumerState<FavoriteArtistsScreen> createState() => _FavoriteArtistsScreenState();
}

class _FavoriteArtistsScreenState extends ConsumerState<FavoriteArtistsScreen> {
  /// As they were when the page opened: a row does not jump away from under
  /// the finger that tapped it.
  Set<String>? _first;

  @override
  Widget build(BuildContext context) {
    final favorites = ref.watch(favoriteArtistsProvider);
    final artists = groupArtists(ref.watch(songsProvider).value ?? const <Song>[]);
    final rows = <(String, ArtistSummary?, ArtistGroup?)>[];
    if (favorites.value case final list?) {
      final mine = {for (final a in artists) normalizeForSearch(a.name): a};
      _first ??= {for (final a in list) normalizeForSearch(a.name)};
      for (final a in list) {
        final key = normalizeForSearch(a.name);
        if (_first!.contains(key)) rows.add((a.name, a, mine.remove(key)));
      }
      final others = mine.values.toList()..sort((a, b) => b.songs.length.compareTo(a.songs.length));
      rows.addAll([for (final a in others) (a.name, null, a)]);
    }
    return Scaffold(
      appBar: AppBar(title: const Text('Artisti preferiti')),
      body: ReadableWidth(
        child: switch (favorites) {
          AsyncValue(:final error?) when !favorites.hasValue => Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(apiErrorMessage(error), textAlign: TextAlign.center),
                TextButton(
                  onPressed: () => ref.invalidate(favoriteArtistsProvider),
                  child: const Text('Riprova'),
                ),
              ],
            ),
          ),
          AsyncValue(hasValue: false) => const Center(child: CircularProgressIndicator()),
          _ => ListView.builder(
            itemCount: rows.length,
            itemBuilder: (context, i) {
              final (name, artist, group) = rows[i];
              final picture = group != null
                  ? CoverArt(song: group.coverSong, size: 48)
                  : NetImage(artist?.pictureUrl, size: 48);
              return ListTile(
                key: ValueKey(normalizeForSearch(name)),
                leading: ClipOval(
                  child: SizedBox.square(
                    dimension: 48,
                    child: ArtistPicture(name: name, size: 48, fallback: picture),
                  ),
                ),
                title: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis),
                subtitle: group == null
                    ? null
                    : Text(
                        group.songs.length == 1 ? '1 brano' : '${group.songs.length} brani',
                        style: const TextStyle(color: LpColors.textSecondary),
                      ),
                trailing: FavoriteArtistButton(name: name, artist: artist),
              );
            },
          ),
        },
      ),
    );
  }
}
