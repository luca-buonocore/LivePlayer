import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';

import '../../core/theme.dart';
import '../../data/db/database.dart';
import '../search/search_logic.dart';
import 'player_controller.dart';
import '../usage/usage.dart';

/// One line of synced lyrics: sung from [at].
class LyricLine {
  const LyricLine(this.at, this.text);
  final Duration at;
  final String text;
}

/// A song's lyrics: [synced] line by line with their times when known,
/// else just the [plain] text.
class Lyrics {
  const Lyrics({this.synced, this.plain});
  final List<LyricLine>? synced;
  final String? plain;

  bool get isEmpty => (synced == null || synced!.isEmpty) && (plain?.trim().isEmpty ?? true);
}

final _time = RegExp(r'\[(\d+):(\d+(?:\.\d+)?)\]');

/// Lines of an LRC text ("[01:02.34] words"), in time order. A line with
/// more than one time is sung more than once.
List<LyricLine> parseLrc(String lrc) {
  final lines = <LyricLine>[];
  for (final raw in const LineSplitter().convert(lrc)) {
    final times = _time.allMatches(raw).toList();
    if (times.isEmpty) continue;
    final text = raw.substring(times.last.end).trim();
    for (final m in times) {
      final ms = (int.parse(m[1]!) * 60 + double.parse(m[2]!)) * 1000;
      lines.add(LyricLine(Duration(milliseconds: ms.round()), text));
    }
  }
  lines.sort((a, b) => a.at.compareTo(b.at));
  return lines;
}

/// The index of the line sung at [position] (-1 before the first).
int currentLine(List<LyricLine> lines, Duration position) {
  var i = -1;
  for (var j = 0; j < lines.length; j++) {
    if (lines[j].at > position) break;
    i = j;
  }
  return i;
}

typedef LyricsQuery = ({String title, String artist, String? album, int? seconds});

LyricsQuery lyricsQueryOf(Song song) => (
  title: song.title,
  artist: mainArtistOf(song.artist),
  album: song.album,
  seconds: song.durationMs == null ? null : (song.durationMs! / 1000).round(),
);

/// Lyrics from LRCLIB (free, no key). Null when it has none.
final lyricsProvider = FutureProvider.family<Lyrics?, LyricsQuery>((ref, q) => fetchLyrics(q));

/// Starts loading [song]'s lyrics (kept for when the player shows them).
void prefetchLyrics(WidgetRef ref, Song song) {
  ref.read(lyricsProvider(lyricsQueryOf(song)).future).ignore();
}

Future<Lyrics?> fetchLyrics(LyricsQuery q, {http.Client? client}) async {
  final c = client ?? http.Client();
  const headers = {'User-Agent': 'lp-client/1.0'};
  Lyrics? from(Map<String, Object?> j) {
    final synced = j['syncedLyrics'] as String?;
    final lyrics = Lyrics(
      synced: synced == null ? null : parseLrc(synced),
      plain: j['plainLyrics'] as String?,
    );
    return lyrics.isEmpty ? null : lyrics;
  }

  try {
    // The exact song first (same album and length), then a search.
    final exact = await c
        .get(
          Uri.https('lrclib.net', '/api/get', {
            'track_name': q.title,
            'artist_name': q.artist,
            'album_name': ?q.album,
            if (q.seconds != null) 'duration': '${q.seconds}',
          }),
          headers: headers,
        )
        .timeout(const Duration(seconds: 10));
    if (exact.statusCode == 200) {
      final found = from(jsonDecode(utf8.decode(exact.bodyBytes)) as Map<String, Object?>);
      if (found != null) return found;
    }
    final search = await c
        .get(
          Uri.https('lrclib.net', '/api/search', {'track_name': q.title, 'artist_name': q.artist}),
          headers: headers,
        )
        .timeout(const Duration(seconds: 10));
    if (search.statusCode != 200) return null;
    final results = (jsonDecode(utf8.decode(search.bodyBytes)) as List)
        .cast<Map<String, Object?>>();
    // Synced ones first, then the closest in length.
    int score(Map<String, Object?> r) {
      final d = (r['duration'] as num?)?.round();
      final off = q.seconds == null || d == null ? 30 : (d - q.seconds!).abs();
      return (r['syncedLyrics'] == null ? 1000 : 0) + off;
    }

    results.sort((a, b) => score(a) - score(b));
    for (final r in results) {
      final found = from(r);
      if (found != null) return found;
    }
    return null;
  } finally {
    if (client == null) c.close();
  }
}

/// The lyrics of [song], the line being sung lit and kept in view; a tap on
/// a line jumps there. Nothing at all while loading or when there are none.
class LyricsView extends ConsumerStatefulWidget {
  const LyricsView({super.key, required this.song});

  final Song song;

  @override
  ConsumerState<LyricsView> createState() => _LyricsViewState();
}

class _LyricsViewState extends ConsumerState<LyricsView> {
  final _keys = <int, GlobalKey>{};
  int _shown = -2;

  void _follow(int line) {
    if (line == _shown) return;
    _shown = line;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final target = _keys[line < 0 ? 0 : line]?.currentContext;
      if (target == null || !mounted) return;
      Scrollable.ensureVisible(
        target,
        alignment: 0.4,
        duration: const Duration(milliseconds: 350),
        curve: Curves.easeOutCubic,
      );
    });
  }

  @override
  void didUpdateWidget(LyricsView old) {
    super.didUpdateWidget(old);
    if (old.song.id != widget.song.id) {
      _keys.clear();
      _shown = -2;
    }
  }

  @override
  Widget build(BuildContext context) {
    final lyrics = ref.watch(lyricsProvider(lyricsQueryOf(widget.song)));
    return switch (lyrics) {
      AsyncData(value: final l?) => _fade(
        l.synced != null && l.synced!.isNotEmpty
            ? _synced(l.synced!)
            : SingleChildScrollView(
                padding: const EdgeInsets.symmetric(vertical: 40),
                child: Text(l.plain!, style: _style(false)),
              ),
      ),
      // Loading, or none: nothing at all.
      _ => const SizedBox.shrink(),
    };
  }

  Widget _synced(List<LyricLine> lines) {
    final position = ref.watch(positionProvider).value ?? Duration.zero;
    final now = currentLine(lines, position);
    _follow(now);
    return SingleChildScrollView(
      padding: const EdgeInsets.symmetric(vertical: 120),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final (i, line) in lines.indexed)
            InkWell(
              key: _keys.putIfAbsent(i, GlobalKey.new),
              onTap: () {
                ref.read(usageProvider).seeked(SeekWith.lyrics);
                ref.read(playerControllerProvider.notifier).seek(line.at);
              },
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: AnimatedDefaultTextStyle(
                  duration: const Duration(milliseconds: 200),
                  style: _style(i == now),
                  child: Text(line.text.isEmpty ? '♪' : line.text),
                ),
              ),
            ),
        ],
      ),
    );
  }

  TextStyle _style(bool current) => TextStyle(
    fontFamily: LpFonts.display,
    fontSize: 22,
    height: 1.3,
    fontWeight: FontWeight.w700,
    color: current ? LpColors.textPrimary : LpColors.textSecondary.withValues(alpha: 0.5),
  );

  /// The top and bottom fade out, so lines come and go softly.
  // In its own layer: the fade-in of the panel (an opacity) cannot be
  // passed down to a shader mask (Impeller warns on every frame).
  Widget _fade(Widget child) => RepaintBoundary(child: _mask(child));

  Widget _mask(Widget child) => ShaderMask(
    blendMode: BlendMode.dstIn,
    shaderCallback: (rect) => const LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: [Colors.transparent, Colors.white, Colors.white, Colors.transparent],
      stops: [0, 0.15, 0.85, 1],
    ).createShader(rect),
    child: child,
  );
}
