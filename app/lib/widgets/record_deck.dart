import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../core/theme.dart';
import '../features/player/disc_scrubber.dart' show TurnRecognizer;
import 'vinyl_disc.dart';

/// Where things are on the [RecordDeck], drawn on a 390 × 330 board that is
/// then scaled as a whole. The needle goes from the edge of the record (the
/// first song) to its label (the last one).
abstract final class DeckGeometry {
  static const board = Size(390, 330);
  static const centre = Offset(168, 162);
  static const disc = 298.0;
  static const platter = 316.0;

  /// The needle on the first and on the last song, from the [centre].
  static const outer = 141.0;
  static const inner = 54.0;

  /// The arm turns around here.
  static const pivot = Offset(346, 46);

  /// The needle from the [pivot], as the arm is drawn (not turned).
  static const _needle = Offset(-48.6, 189);

  /// How far from the centre the needle is at [position] (0 to 1).
  static double radiusAt(double position) => outer - position * (outer - inner);

  /// The position (0 to 1) under a finger at [local].
  static double positionAt(Offset local) =>
      ((outer - (local - centre).distance) / (outer - inner)).clamp(0.0, 1.0);

  /// How much the arm is turned (radians) for the needle to be at [position]:
  /// the triangle pivot, centre, needle has its three sides known.
  static double armAngle(double position) {
    final toCentre = centre - pivot;
    final d = toCentre.distance;
    final arm = _needle.distance;
    final r = radiusAt(position);
    final atPivot = math.acos((d * d + arm * arm - r * r) / (2 * d * arm));
    return toCentre.direction - atPivot - _needle.direction;
  }

  /// The needle at [position], on the board.
  static Offset needleAt(double position) =>
      pivot + Offset.fromDirection(_needle.direction + armAngle(position), _needle.distance);
}

/// A playlist as a record on the turntable. Its songs are the bands of the
/// record; the arm is a handle on the list: dragged, it goes to any song,
/// however long the playlist.
class RecordDeck extends StatefulWidget {
  const RecordDeck({
    super.key,
    required this.label,
    required this.spinKey,
    required this.count,
    required this.current,
    required this.spinning,
    required this.position,
    required this.onSeek,
    required this.onSeekEnd,
  });

  /// The picture in the middle of the record.
  final Widget label;

  /// Which record this is, for its angle (see [VinylDisc.spinKey]).
  final int spinKey;

  /// How many songs are on the record.
  final int count;

  /// The song being played, if it is on this record.
  final int? current;
  final bool spinning;

  /// Where the needle is, 0 (first song) to 1 (last).
  final ValueNotifier<double> position;

  /// The arm was dragged to this song. [position] has moved already.
  final ValueChanged<int> onSeek;
  final VoidCallback onSeekEnd;

  /// The song under the needle at [position], out of [count].
  static int songAt(double position, int count) =>
      count == 0 ? 0 : (position * (count - 1)).round();

  /// Where the needle is on song [index], out of [count].
  static double positionOf(int index, int count) =>
      count < 2 ? 0 : (index / (count - 1)).clamp(0.0, 1.0);

  @override
  State<RecordDeck> createState() => _RecordDeckState();
}

class _RecordDeckState extends State<RecordDeck> {
  bool _held = false;
  int? _last;

  void _drag(Offset local) {
    if (widget.count == 0) return;
    widget.position.value = DeckGeometry.positionAt(local);
    final song = RecordDeck.songAt(widget.position.value, widget.count);
    if (song == _last) return;
    // A tick for each song, at most 40 over the whole record.
    final step = math.max(1, widget.count ~/ 40);
    if (_last == null || _last! ~/ step != song ~/ step) HapticFeedback.selectionClick();
    _last = song;
    widget.onSeek(song);
  }

  void _start(DragStartDetails d) {
    if (widget.count == 0) return;
    setState(() => _held = true);
    _drag(d.localPosition);
  }

  void _end() {
    if (!_held) return;
    _last = null;
    setState(() => _held = false);
    widget.onSeekEnd();
  }

  /// The song [by] songs from the one under the needle.
  int _songFrom(double position, int by) =>
      (RecordDeck.songAt(position, widget.count) + by).clamp(0, widget.count - 1);

  /// The same, read aloud: "324 di 512".
  String _place(double position, int by) => '${_songFrom(position, by) + 1} di ${widget.count}';

  void _step(int by) {
    final song = _songFrom(widget.position.value, by);
    widget.position.value = RecordDeck.positionOf(song, widget.count);
    widget.onSeek(song);
    widget.onSeekEnd();
  }

  @override
  Widget build(BuildContext context) {
    final n = widget.count;
    return MouseRegion(
      cursor: n == 0
          ? MouseCursor.defer
          : _held
          ? SystemMouseCursors.grabbing
          : SystemMouseCursors.grab,
      child: FittedBox(
        child: SizedBox.fromSize(
          size: DeckGeometry.board,
          child: ValueListenableBuilder(
            valueListenable: widget.position,
            builder: (context, position, record) => Semantics(
              slider: n > 0,
              label: 'Posizione nella playlist',
              value: n == 0 ? null : _place(position, 0),
              increasedValue: n == 0 ? null : _place(position, 1),
              decreasedValue: n == 0 ? null : _place(position, -1),
              onIncrease: n == 0 ? null : () => _step(1),
              onDecrease: n == 0 ? null : () => _step(-1),
              child: RawGestureDetector(
                behavior: HitTestBehavior.opaque,
                gestures: {
                  TurnRecognizer: GestureRecognizerFactoryWithHandlers<TurnRecognizer>(
                    TurnRecognizer.new,
                    (r) => r
                      ..onStart = _start
                      ..onUpdate = ((d) => _drag(d.localPosition))
                      ..onEnd = ((_) => _end())
                      ..onCancel = _end,
                  ),
                },
                child: Stack(
                  children: [
                    record!,
                    Positioned.fill(
                      child: _Arm(position: position, held: _held),
                    ),
                    Positioned.fromRect(
                      rect: Rect.fromCenter(center: DeckGeometry.centre, width: 104, height: 88),
                      child: IgnorePointer(
                        child: AnimatedOpacity(
                          opacity: _held ? 1 : 0,
                          duration: const Duration(milliseconds: 160),
                          child: _SongNumber(number: RecordDeck.songAt(position, n) + 1, of: n),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            child: RepaintBoundary(child: _record()),
          ),
        ),
      ),
    );
  }

  Widget _record() => Stack(
    children: [
      Positioned.fromRect(
        rect: Rect.fromCircle(center: DeckGeometry.centre, radius: DeckGeometry.platter / 2),
        child: const DecoratedBox(
          decoration: BoxDecoration(color: LpColors.surface, shape: BoxShape.circle),
        ),
      ),
      Positioned.fromRect(
        rect: Rect.fromCircle(center: DeckGeometry.centre, radius: DeckGeometry.disc / 2),
        child: VinylDisc(
          song: null,
          size: DeckGeometry.disc,
          spinning: widget.spinning,
          labelFraction: 0.36,
          label: widget.label,
          spinKey: widget.spinKey,
        ),
      ),
      Positioned.fill(
        child: CustomPaint(
          painter: _BandsPainter(count: widget.count, current: widget.current),
        ),
      ),
    ],
  );
}

/// "324 di 512", over the label while the arm is dragged.
class _SongNumber extends StatelessWidget {
  const _SongNumber({required this.number, required this.of});

  final int number;
  final int of;

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: LpColors.textPrimary,
    child: MediaQuery.withNoTextScaling(
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Column(
          children: [
            Text(
              '$number',
              style: const TextStyle(
                fontFamily: LpFonts.poster,
                fontSize: 42,
                height: 1.1,
                color: LpColors.background,
              ),
            ),
            Text(
              'di $of',
              style: const TextStyle(
                fontSize: 17,
                height: 1.2,
                fontWeight: FontWeight.w700,
                color: LpColors.background,
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

/// The songs on the record: a line between one and the next, and the one
/// being played in red. Past [_countable] songs the lines only say "many".
class _BandsPainter extends CustomPainter {
  _BandsPainter({required this.count, required this.current});

  final int count;
  final int? current;

  static const _countable = 40;
  static const _dense = 70;

  @override
  void paint(Canvas canvas, Size size) {
    if (count == 0) return;
    final few = count <= _countable;
    final lines = few ? count : _dense;
    final line = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = few ? 1.6 : 0.7
      ..color = Colors.white.withValues(alpha: few ? 0.32 : 0.13);
    for (var i = 0; i <= lines; i++) {
      canvas.drawCircle(DeckGeometry.centre, DeckGeometry.radiusAt(i / lines), line);
    }
    final playing = current;
    if (playing == null) return;
    final band = (DeckGeometry.outer - DeckGeometry.inner) / count;
    canvas.drawCircle(
      DeckGeometry.centre,
      DeckGeometry.radiusAt((playing + 0.5) / count),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = math.max(2.4, band - 1.6)
        ..color = LpColors.accentBright.withValues(alpha: few ? 0.8 : 1),
    );
  }

  @override
  bool shouldRepaint(_BandsPainter old) => old.count != count || old.current != current;
}

class _Arm extends StatelessWidget {
  const _Arm({required this.position, required this.held});

  final double position;
  final bool held;

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder(
    tween: Tween<double>(end: DeckGeometry.armAngle(position)),
    // It follows the finger, and glides when the record changes.
    duration: held ? Duration.zero : const Duration(milliseconds: 260),
    curve: Curves.easeOutCubic,
    builder: (context, angle, _) => CustomPaint(painter: _ArmPainter(angle)),
  );
}

/// The arm of the brand turntable, with a red grip where the finger goes.
class _ArmPainter extends CustomPainter {
  _ArmPainter(this.angle);

  final double angle;

  @override
  void paint(Canvas canvas, Size size) {
    final white = Paint()..color = LpColors.textPrimary;
    canvas
      ..save()
      ..translate(DeckGeometry.pivot.dx, DeckGeometry.pivot.dy)
      ..rotate(angle)
      ..drawPath(
        Path()
          ..lineTo(0, 128)
          ..lineTo(-36, 174),
        Paint()
          ..color = LpColors.textPrimary
          ..style = PaintingStyle.stroke
          ..strokeWidth = 7
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round,
      )
      ..drawCircle(Offset.zero, 18, white)
      ..drawRRect(
        RRect.fromRectAndRadius(const Rect.fromLTWH(-12, -38, 24, 18), const Radius.circular(5)),
        white,
      )
      ..translate(-40, 177)
      ..rotate(37 * math.pi / 180)
      ..drawRRect(
        RRect.fromRectAndRadius(const Rect.fromLTWH(-13, -19, 27, 38), const Radius.circular(5)),
        Paint()..color = LpColors.accentBright,
      );
    final grip = Paint()
      ..color = LpColors.textPrimary
      ..strokeWidth = 2.2
      ..strokeCap = StrokeCap.round;
    for (final y in const [-8.0, -1.0, 6.0]) {
      canvas.drawLine(Offset(-7, y), Offset(8, y), grip);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_ArmPainter old) => old.angle != angle;
}
