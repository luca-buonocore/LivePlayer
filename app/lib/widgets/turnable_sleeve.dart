import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/gestures.dart' show PointerScrollEvent;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/theme.dart';
import 'cover_color.dart';
import '../features/library/back_cover.dart';
import '../features/library/library_logic.dart' show vinylSideCode;
import 'lp_logo.dart';

/// What the back of a sleeve shows: the photo of the original vinyl's back
/// when someone took one, else a back drawn from these (tracklist, year).
class SleeveBackInfo {
  const SleeveBackInfo({
    required this.artist,
    required this.title,
    required this.tracks,
    this.year,
    this.tint,
    this.cover,
  });

  final String artist;
  final String title;
  final List<({String title, int? seconds})> tracks;
  final int? year;

  /// The cover's colour, for the edge (and the back until [cover] is read).
  final Color? tint;

  /// The front: the drawn back takes its colours ([coverPalette]).
  final ImageProvider? cover;
}

/// A record sleeve in 3D: drag it (finger or mouse) to turn it around and
/// see its back; tap it to flip it. Pinch or scroll to zoom.
///
/// No words say it can turn: it shows it. It turns around once while it
/// flies in (the zoom draws it with [SleevePose], like the awards of Apple
/// Fitness), then sways a little so the light moves on it until it is
/// touched; under a mouse it leans towards the pointer and the cursor is a
/// hand that grabs.
class TurnableSleeve extends StatefulWidget {
  const TurnableSleeve({
    super.key,
    required this.side,
    required this.front,
    required this.back,
    this.controller,
    this.onBack,
  });

  final double side;
  final Widget front;
  final SleeveBackInfo back;
  final TurnableSleeveController? controller;

  /// The user turned it to its back.
  final VoidCallback? onBack;

  @override
  State<TurnableSleeve> createState() => _TurnableSleeveState();
}

/// Lets the page turn the sleeve back to its front before it closes.
class TurnableSleeveController {
  _TurnableSleeveState? _state;

  /// Turns it to the front (at once if it already is).
  Future<void> showFront() => _state?._settle(front: true) ?? Future.value();
}

class _TurnableSleeveState extends State<TurnableSleeve> with TickerProviderStateMixin {
  /// Around the vertical axis (0: front, pi: back) and a little tilt.
  double _turn = 0;
  double _tilt = 0;
  double _zoom = 1;
  double _zoomAtStart = 1;
  late final AnimationController _settler = AnimationController(vsync: this);

  /// The slow sway until the first touch.
  late final AnimationController _idle = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 6),
  )..repeat();

  /// Touched (or dragged) once: no more sway, no intro turn.
  bool _touched = false;
  bool _grabbing = false;

  /// Leaning towards the mouse pointer, -1..1 from the centre.
  Offset _pointer = Offset.zero;

  @override
  void initState() {
    super.initState();
    widget.controller?._state = this;
  }

  void _touch() {
    if (_touched) return;
    _touched = true;
    _idle.stop();
  }

  @override
  void dispose() {
    if (widget.controller?._state == this) widget.controller?._state = null;
    _settler.dispose();
    _idle.dispose();
    super.dispose();
  }

  /// To the nearest face (or the front), carried on by [velocity] (rad/s).
  Future<void> _settle({bool front = false, double velocity = 0}) async {
    final ahead = _turn + velocity * 0.18;
    var target = (ahead / math.pi).round() * math.pi;
    if (front) target = (_turn / (2 * math.pi)).round() * 2 * math.pi;
    _tellBack(target);
    final fromTurn = _turn;
    final fromTilt = _tilt;
    final distance = (target - fromTurn).abs();
    if (distance < 1e-3 && fromTilt.abs() < 1e-3) return;
    _settler.duration = Duration(milliseconds: (260 + distance * 140).round().clamp(260, 650));
    final curve = CurvedAnimation(parent: _settler, curve: Curves.easeOutCubic);
    void step() => setState(() {
      _turn = fromTurn + (target - fromTurn) * curve.value;
      _tilt = fromTilt * (1 - curve.value);
    });
    _settler.addListener(step);
    try {
      await _settler.forward(from: 0).orCancel;
    } on TickerCanceled {
      // A new drag took over.
    } finally {
      _settler.removeListener(step);
    }
  }

  /// To the other face.
  void _flip() {
    _touch();
    _settler.stop();
    final target = ((_turn / math.pi).round() + 1) * math.pi;
    _tellBack(target);
    _turnTo(target);
  }

  bool _backSeen = false;
  void _tellBack(double target) {
    if (_backSeen || (target / math.pi).round().isEven) return;
    _backSeen = true;
    widget.onBack?.call();
  }

  Future<void> _turnTo(
    double target, {
    Duration duration = const Duration(milliseconds: 620),
  }) async {
    final from = _turn;
    _settler.duration = duration;
    final curve = CurvedAnimation(parent: _settler, curve: Curves.easeInOutCubic);
    void step() => setState(() => _turn = from + (target - from) * curve.value);
    _settler.addListener(step);
    try {
      await _settler.forward(from: 0).orCancel;
    } on TickerCanceled {
      // A drag took over.
    } finally {
      _settler.removeListener(step);
    }
  }

  @override
  Widget build(BuildContext context) =>
      AnimatedBuilder(animation: _idle, builder: (context, _) => _sleeve(context));

  Widget _sleeve(BuildContext context) {
    final side = widget.side;
    final sway = _touched ? 0.0 : _idle.value * 2 * math.pi;
    final lean = _grabbing ? Offset.zero : _pointer;
    final turn = _turn + math.sin(sway) * 0.07 + lean.dx * 0.2;
    final tilt = _tilt + math.cos(sway) * 0.035 - lean.dy * 0.14;
    return Listener(
      // Mouse wheel: zoom.
      onPointerSignal: (e) {
        if (e is PointerScrollEvent) {
          setState(() => _zoom = (_zoom * math.exp(-e.scrollDelta.dy / 400)).clamp(1.0, 3.0));
        }
      },
      child: MouseRegion(
        cursor: _grabbing ? SystemMouseCursors.grabbing : SystemMouseCursors.grab,
        onHover: (e) => setState(() {
          _pointer = Offset(
            (e.localPosition.dx / side * 2 - 1).clamp(-1.0, 1.0),
            (e.localPosition.dy / side * 2 - 1).clamp(-1.0, 1.0),
          );
        }),
        onExit: (_) => setState(() => _pointer = Offset.zero),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: _flip,
          onScaleStart: (_) {
            _touch();
            _settler.stop();
            _zoomAtStart = _zoom;
            setState(() => _grabbing = true);
          },
          onScaleUpdate: (d) => setState(() {
            if (d.pointerCount > 1) {
              _zoom = (_zoomAtStart * d.scale).clamp(1.0, 3.0);
            } else {
              _turn += d.focalPointDelta.dx / side * math.pi;
              _tilt = (_tilt - d.focalPointDelta.dy / side * 1.2).clamp(-0.45, 0.45);
            }
          }),
          onScaleEnd: (d) {
            setState(() => _grabbing = false);
            _settle(velocity: d.velocity.pixelsPerSecond.dx / side * math.pi);
          },
          child: SizedBox.square(
            dimension: side,
            child: Transform.scale(
              scale: _zoom,
              child: SleevePose(
                side: side,
                turn: turn,
                tilt: tilt,
                front: widget.front,
                back: widget.back,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The sleeve turned by [turn] (around the vertical axis: 0 front, pi
/// back) and tilted by [tilt]: its face towards the viewer, shaded by the
/// angle, and its edge while it turns. Also drawn by the zoom while it
/// flies in, turning.
class SleevePose extends StatelessWidget {
  const SleevePose({
    super.key,
    required this.side,
    required this.turn,
    required this.front,
    required this.back,
    this.tilt = 0,
  });

  final double side;
  final double turn;
  final double tilt;
  final Widget front;
  final SleeveBackInfo back;

  /// A record sleeve is about 3 mm thick on 31 cm.
  double get thickness => math.max(3, side * 0.012);

  @override
  Widget build(BuildContext context) {
    final cosT = math.cos(turn);
    final sinT = math.sin(turn);
    final showFront = cosT >= 0;
    // The face towards the viewer, a little darker as it turns away.
    final shade = (1 - cosT.abs()) * 0.55;

    Matrix4 base() => Matrix4.identity()
      // A camera about two sleeves away: depth without a fisheye.
      ..setEntry(3, 2, 0.45 / side)
      ..rotateX(tilt)
      ..rotateY(turn);

    final face = Transform(
      alignment: Alignment.center,
      transform: base()
        ..translateByDouble(0, 0, showFront ? -thickness / 2 : thickness / 2, 1)
        ..rotateY(showFront ? 0 : math.pi),
      child: _Shaded(
        shade: shade,
        sheen: showFront ? sinT : -sinT,
        child: SizedBox.square(
          dimension: side,
          child: showFront ? front : _Back(info: back, side: side),
        ),
      ),
    );

    // The spine: the edge towards the viewer, seen while it turns.
    final edge = sinT.abs() < 0.04
        ? null
        : Transform(
            alignment: Alignment.center,
            transform: base()
              ..translateByDouble(sinT > 0 ? side / 2 : -side / 2, 0, 0, 1)
              ..rotateY(math.pi / 2),
            child: Container(
              width: thickness,
              height: side,
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    Color.lerp(back.tint ?? LpColors.surfaceHigh, Colors.black, 0.35)!,
                    Color.lerp(back.tint ?? LpColors.surfaceHigh, Colors.black, 0.6)!,
                  ],
                ),
              ),
            ),
          );

    return Stack(
      clipBehavior: Clip.none,
      alignment: Alignment.center,
      // The edge last: the near side of the sleeve, over its face.
      children: [face, ?edge],
    );
  }
}

/// Darker as the face turns away from the light, with a soft reflection
/// sliding across it.
class _Shaded extends StatelessWidget {
  const _Shaded({required this.shade, required this.sheen, required this.child});

  final double shade;
  final double sheen;
  final Widget child;

  @override
  Widget build(BuildContext context) => Stack(
    children: [
      child,
      Positioned.fill(
        child: IgnorePointer(
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment(-1 + sheen, -1),
                end: Alignment(1 + sheen, 1),
                colors: [
                  Colors.white.withValues(alpha: 0.10 * (1 - shade)),
                  Colors.transparent,
                  Colors.black.withValues(alpha: shade),
                ],
                stops: const [0, 0.45, 1],
              ),
            ),
          ),
        ),
      ),
    ],
  );
}

/// The photo of the original back when there is one, else a drawn one.
class _Back extends ConsumerWidget {
  const _Back({required this.info, required this.side});

  final SleeveBackInfo info;
  final double side;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final File? photo = ref
        .watch(backCoverProvider((artist: info.artist, title: info.title)))
        .value;
    if (photo != null) {
      // A vinyl back is square; a CD one (the tray card) is wider: whole, on
      // card of the cover's colour.
      final card = Color.lerp(info.tint ?? LpColors.surfaceHigh, const Color(0xFF0E0E0E), 0.8)!;
      return ColoredBox(
        color: card,
        child: Image.file(
          photo,
          width: side,
          height: side,
          fit: BoxFit.contain,
          errorBuilder: (_, _, _) => GeneratedSleeveBack(info: info, side: side),
        ),
      );
    }
    return GeneratedSleeveBack(info: info, side: side);
  }
}

/// A back in the style of a 70s LP: title, the tracklist by side with the
/// lengths, the label's logo, speed, year and a barcode.
///
/// Printed in the colours of the front, like a real one: the paper is the
/// main colour of the cover, as it is (not darkened), the names of the
/// sides its second colour, the text black or white, whichever reads.
class GeneratedSleeveBack extends StatefulWidget {
  const GeneratedSleeveBack({super.key, required this.info, required this.side});

  final SleeveBackInfo info;
  final double side;

  @override
  State<GeneratedSleeveBack> createState() => _GeneratedSleeveBackState();
}

class _GeneratedSleeveBackState extends State<GeneratedSleeveBack> {
  CoverPalette? _palette;

  @override
  void initState() {
    super.initState();
    final cover = widget.info.cover;
    if (cover != null) {
      coverPalette('${widget.info.artist}|${widget.info.title}', cover).then((p) {
        if (mounted && p != null) setState(() => _palette = p);
      });
    }
  }

  SleeveBackInfo get info => widget.info;

  @override
  Widget build(BuildContext context) {
    final s = widget.side;
    final paper = _palette?.main ?? info.tint ?? LpColors.surfaceHigh;
    final light = paper.computeLuminance() > 0.4;
    final base = light ? const Color(0xFF121212) : Colors.white;
    final ink = base.withValues(alpha: 0.92);
    final faint = base.withValues(alpha: 0.6);
    // The second colour of the cover when it reads on the paper.
    final second = _palette?.second;
    final mark = second != null && _contrast(second, paper) >= 2.6 ? second : ink;
    final tracks = info.tracks;
    final sideA = (tracks.length + 1) ~/ 2;
    final rows = math.max(sideA, 1);
    // Small enough for the longest side to fit, never huge.
    final listHeight = s * 0.5;
    final font = math.min(s * 0.03, listHeight / rows / 1.55);

    Widget column(String name, int from, int to) => Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            name,
            style: TextStyle(
              fontFamily: LpFonts.poster,
              fontSize: font * 1.25,
              height: 1,
              letterSpacing: font * 0.08,
              color: mark,
            ),
          ),
          SizedBox(height: font * 0.5),
          for (var i = from; i < to; i++)
            Padding(
              padding: EdgeInsets.only(bottom: font * 0.42),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                children: [
                  SizedBox(
                    width: font * 2.2,
                    child: Text(
                      vinylSideCode(i, tracks.length),
                      style: TextStyle(
                        fontFamily: LpFonts.label,
                        fontSize: font * 0.8,
                        color: faint,
                      ),
                    ),
                  ),
                  Expanded(
                    child: Text(
                      tracks[i].title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: font,
                        fontWeight: FontWeight.w700,
                        color: ink,
                        height: 1.1,
                      ),
                    ),
                  ),
                  if (tracks[i].seconds != null)
                    Padding(
                      padding: EdgeInsets.only(left: font * 0.4, right: font * 0.8),
                      child: Text(
                        _length(tracks[i].seconds!),
                        style: TextStyle(
                          fontFamily: LpFonts.label,
                          fontSize: font * 0.8,
                          color: faint,
                        ),
                      ),
                    ),
                ],
              ),
            ),
        ],
      ),
    );

    return DefaultTextStyle(
      style: const TextStyle(fontFamily: LpFonts.body, decoration: TextDecoration.none),
      child: _sheet(s, base, mark, paper, ink, faint, listHeight, column, sideA),
    );
  }

  static double _contrast(Color a, Color b) {
    final la = a.computeLuminance(), lb = b.computeLuminance();
    return (math.max(la, lb) + 0.05) / (math.min(la, lb) + 0.05);
  }

  Widget _sheet(
    double s,
    Color base,
    Color mark,
    Color paper,
    Color ink,
    Color faint,
    double listHeight,
    Widget Function(String, int, int) column,
    int sideA,
  ) {
    final tracks = info.tracks;
    return Container(
      width: s,
      height: s,
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          // The light on printed card: barely there.
          colors: [Color.lerp(paper, Colors.white, 0.05)!, paper],
        ),
      ),
      padding: EdgeInsets.all(s * 0.07),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Big like a poster; a long name gets smaller, never cut.
          SizedBox(
            width: double.infinity,
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text(
                info.artist.toUpperCase(),
                maxLines: 1,
                style: TextStyle(
                  fontFamily: LpFonts.poster,
                  fontSize: s * 0.115,
                  height: 1,
                  color: ink,
                ),
              ),
            ),
          ),
          SizedBox(height: s * 0.01),
          Text(
            info.title.toUpperCase(),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontFamily: LpFonts.poster,
              fontSize: s * 0.05,
              height: 1,
              letterSpacing: s * 0.003,
              color: mark,
            ),
          ),
          SizedBox(height: s * 0.035),
          Container(height: math.max(1, s * 0.002), color: base.withValues(alpha: 0.2)),
          SizedBox(height: s * 0.035),
          SizedBox(
            height: listHeight,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                column('LATO A', 0, sideA),
                SizedBox(width: s * 0.04),
                column('LATO B', sideA, tracks.length),
              ],
            ),
          ),
          const Spacer(),
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              LpLogo(size: s * 0.075, color: mark),
              SizedBox(width: s * 0.02),
              Expanded(
                child: Text(
                  [
                    'LIVEPLAYER RECORDS',
                    '33 GIRI · STEREO',
                    if (info.year != null) '${info.year}',
                  ].join('\n'),
                  style: TextStyle(
                    fontFamily: LpFonts.label,
                    fontSize: s * 0.019,
                    height: 1.35,
                    color: faint,
                  ),
                ),
              ),
              SizedBox(
                width: s * 0.2,
                height: s * 0.075,
                child: ColoredBox(
                  color: Colors.white,
                  child: Padding(
                    padding: EdgeInsets.all(s * 0.008),
                    child: CustomPaint(painter: _Barcode('${info.artist}|${info.title}')),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  static String _length(int seconds) =>
      '${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}';
}

/// Bars that look like a barcode, the same for the same album.
class _Barcode extends CustomPainter {
  _Barcode(this.seed);

  final String seed;

  @override
  void paint(Canvas canvas, Size size) {
    final random = math.Random(seed.hashCode);
    final paint = Paint()..color = Colors.black;
    final unit = size.width / 95; // an EAN-13 is 95 modules wide
    var x = 0.0;
    var bar = true;
    while (x < size.width) {
      final w = unit * (1 + random.nextInt(3));
      if (bar) {
        canvas.drawRect(Rect.fromLTWH(x, 0, math.min(w, size.width - x), size.height), paint);
      }
      x += w;
      bar = !bar;
    }
  }

  @override
  bool shouldRepaint(_Barcode old) => old.seed != seed;
}
