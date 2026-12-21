import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../core/theme.dart';
import '../data/db/database.dart';
import 'cover_art.dart';
import 'lp_logo.dart';

/// A record that spins while the music plays: black vinyl with grooves and
/// the cover as the centre label. It stops where it is on pause (like a
/// real turntable) and resumes from there. The light reflection does not
/// rotate, which is what makes the spin readable.
class VinylDisc extends StatefulWidget {
  const VinylDisc({
    super.key,
    required this.song,
    required this.size,
    required this.spinning,
    this.labelFraction = pictureLabel,
    this.label,
    this.spinKey,
  });

  final Song? song;
  final double size;
  final bool spinning;

  /// How much of the disc the cover takes: almost all of it (a picture
  /// disc, the default for small records) or a label with black vinyl
  /// around (the player).
  final double labelFraction;

  /// Replaces the cover of [song] on the label (a playlist's record).
  final Widget? label;

  /// Which record this is, when it is not a song's: discs with the same key
  /// turn together. Songs use their id, so others take negative numbers.
  final int? spinKey;

  /// Every record of the app has the cover on 70% of it.
  static const pictureLabel = 0.7;

  /// The cover on the whole record: only the mini player.
  static const fullPicture = 1.0;

  /// For tests: the clock of the spin, in microseconds.
  @visibleForTesting
  static set debugClock(int Function() clock) => _Spin.clock = clock;

  /// For tests: how far the record of [songId] has turned (null: no song).
  @visibleForTesting
  static double debugTurns(int? songId) => _Spin.of(songId ?? -1).current;

  /// For tests: forget every angle.
  @visibleForTesting
  static void debugReset() => _Spin._bySong.clear();

  /// A finger takes the record of [songId]: it stops turning on its own
  /// (the music goes on) until [letGo].
  static void grab(int songId) => _Spin.of(songId).grab();

  /// Turns the record of [songId] by hand, by [turns] (negative: back).
  static void turnBy(int songId, double turns) => _Spin.of(songId).turnBy(turns);

  static void letGo(int songId) => _Spin.of(songId).letGo();

  @override
  State<VinylDisc> createState() => _VinylDiscState();
}

/// How far the record of a song has turned. Shared by every disc of that
/// song (mini player, player, lists, and the one flying between them while
/// the player opens), so they all show the same angle: a new disc does not
/// start straight and then jump.
class _Spin {
  /// Turns done until [since] (or until now, when stopped).
  double turns = 0;

  /// When it started spinning again; null = stopped.
  int? since;

  static final _bySong = <int, _Spin>{};

  /// One turn every 3.6 s: half of a real 33⅓ rpm, calmer to look at.
  static const _revolutionUs = 3600000;

  static int Function() clock = () => DateTime.now().microsecondsSinceEpoch;

  static int get _now => clock();

  static _Spin of(int key) {
    if (_bySong.length > 64 && !_bySong.containsKey(key)) {
      _bySong.removeWhere((_, s) => s.since == null); // keep the map small
    }
    return _bySong.putIfAbsent(key, _Spin.new);
  }

  double get current => since == null ? turns : turns + (_now - since!) / _revolutionUs;

  void start() {
    if (!grabbed) since ??= _now;
  }

  /// Held by a finger: still, whatever the music does.
  bool grabbed = false;

  /// Something moved it by hand: the discs repaint (a stopped one too).
  static final moved = ChangeNotifier();

  void grab() {
    stop();
    grabbed = true;
  }

  void turnBy(double t) {
    turns += t;
    // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
    moved.notifyListeners();
  }

  void letGo() {
    grabbed = false;
    if (_holders.isNotEmpty) start();
  }

  /// The discs turning it: it stops only when none is (one disc changing
  /// song, like the one flying into an album's sleeve, must not stop the
  /// mini player's).
  final _holders = <Object>{};

  void hold(Object disc) {
    _holders.add(disc);
    start();
  }

  void release(Object disc) {
    if (_holders.remove(disc) && _holders.isEmpty) stop();
  }

  void stop() {
    if (since == null) return;
    turns = current % 1;
    since = null;
  }
}

class _VinylDiscState extends State<VinylDisc> with SingleTickerProviderStateMixin {
  /// Only a clock for repainting while spinning; the angle comes from [_Spin].
  late final AnimationController _ticker = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 1),
  );

  int get _key => _keyOf(widget);

  static int _keyOf(VinylDisc disc) => disc.spinKey ?? disc.song?.id ?? -1;

  @override
  void initState() {
    super.initState();
    if (widget.spinning) {
      _Spin.of(_key).hold(this);
      _ticker.repeat();
    }
  }

  @override
  void didUpdateWidget(VinylDisc old) {
    super.didUpdateWidget(old);
    final oldKey = _keyOf(old);
    if (oldKey != _key) _Spin.of(oldKey).release(this);
    if (widget.spinning) {
      // Continue from where it stopped.
      _Spin.of(_key).hold(this);
      if (!_ticker.isAnimating) _ticker.repeat();
    } else {
      _Spin.of(_key).release(this);
      _ticker.stop();
    }
  }

  @override
  void dispose() {
    _Spin.of(_key).release(this);
    _ticker.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final size = widget.size;
    final labelSize = size * widget.labelFraction;
    final song = widget.song;
    final hasCover = song?.coverPath != null;
    return SizedBox.square(
      dimension: size,
      child: Stack(
        alignment: Alignment.center,
        children: [
          AnimatedBuilder(
            animation: Listenable.merge([_ticker, _Spin.moved]),
            builder: (context, child) =>
                Transform.rotate(angle: _Spin.of(_key).current * 2 * math.pi, child: child),
            child: Stack(
              alignment: Alignment.center,
              children: [
                CustomPaint(size: Size.square(size), painter: _GroovesPainter()),
                ClipOval(
                  child: SizedBox.square(
                    dimension: labelSize,
                    child: widget.label != null
                        ? widget.label!
                        : hasCover
                        ? FittedBox(
                            fit: BoxFit.cover,
                            child: CoverArt(song: song, size: labelSize),
                          )
                        : ColoredBox(
                            color: LpColors.accent,
                            child: Center(
                              // The record of the mark around the hole.
                              child: FractionalTranslation(
                                translation: const Offset(0.11, -0.11),
                                child: LpLogo(size: labelSize * 0.6, color: LpColors.textPrimary),
                              ),
                            ),
                          ),
                  ),
                ),
                // Grooves pressed into the picture, so it still reads as vinyl.
                IgnorePointer(
                  child: CustomPaint(
                    size: Size.square(labelSize),
                    painter: _PictureGroovesPainter(),
                  ),
                ),
                // Centre ring (in proportion to the label) and spindle hole.
                Container(
                  width: labelSize * 0.13,
                  height: labelSize * 0.13,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: const Color(0xFF111111).withValues(alpha: 0.85),
                    border: Border.all(color: Colors.white.withValues(alpha: 0.12)),
                  ),
                ),
                Container(
                  width: math.max(4, size * 0.03),
                  height: math.max(4, size * 0.03),
                  decoration: const BoxDecoration(
                    color: LpColors.background,
                    shape: BoxShape.circle,
                  ),
                ),
              ],
            ),
          ),
          IgnorePointer(
            child: CustomPaint(size: Size.square(size), painter: _SheenPainter()),
          ),
        ],
      ),
    );
  }
}

class _GroovesPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final r = size.shortestSide / 2;
    canvas.drawCircle(
      c,
      r,
      Paint()
        ..shader = const RadialGradient(colors: [Color(0xFF1A1A1A), Color(0xFF0A0A0A)])
            .createShader(Rect.fromCircle(center: c, radius: r)),
    );
    // Grooves between the label and the edge.
    final groove = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = math.max(0.5, r * 0.004);
    final count = (r / 2).clamp(6, 140).round();
    for (var i = 0; i < count; i++) {
      final gr = r * (0.24 + 0.72 * i / count);
      groove.color = Colors.white.withValues(alpha: i % 3 == 0 ? 0.045 : 0.02);
      canvas.drawCircle(c, gr, groove);
    }
    // Lead-in ring and a hint of the brand red at the edge.
    canvas.drawCircle(
      c,
      r * 0.985,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = r * 0.012
        ..color = LpColors.accent.withValues(alpha: 0.22),
    );
    // A small mark so the rotation is visible even with a plain label.
    canvas.drawArc(
      Rect.fromCircle(center: c, radius: r * 0.62),
      -math.pi / 2,
      0.35,
      false,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = r * 0.012
        ..strokeCap = StrokeCap.round
        ..color = Colors.white.withValues(alpha: 0.04),
    );
  }

  @override
  bool shouldRepaint(_GroovesPainter old) => false;
}

class _PictureGroovesPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final r = size.shortestSide / 2;
    final groove = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = math.max(0.5, r * 0.004);
    final count = (r / 5).clamp(4, 40).round();
    for (var i = 0; i < count; i++) {
      groove.color = Colors.black.withValues(alpha: i.isEven ? 0.12 : 0.06);
      canvas.drawCircle(c, r * (0.16 + 0.84 * i / count), groove);
    }
    // Soft edge where the picture meets the black rim.
    canvas.drawCircle(
      c,
      r,
      Paint()
        ..shader = RadialGradient(
          colors: [Colors.transparent, Colors.black.withValues(alpha: 0.35)],
          stops: const [0.88, 1],
        ).createShader(Rect.fromCircle(center: c, radius: r)),
    );
  }

  @override
  bool shouldRepaint(_PictureGroovesPainter old) => false;
}

class _SheenPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final r = size.shortestSide / 2;
    final rect = Rect.fromCircle(center: c, radius: r);
    canvas.drawCircle(
      c,
      r,
      Paint()
        ..shader = SweepGradient(
          colors: [
            Colors.white.withValues(alpha: 0),
            Colors.white.withValues(alpha: 0.09),
            Colors.white.withValues(alpha: 0),
            Colors.white.withValues(alpha: 0),
            Colors.white.withValues(alpha: 0.06),
            Colors.white.withValues(alpha: 0),
          ],
          stops: const [0.0, 0.08, 0.18, 0.5, 0.58, 0.68],
          transform: const GradientRotation(-math.pi / 3),
        ).createShader(rect),
    );
  }

  @override
  bool shouldRepaint(_SheenPainter old) => false;
}
