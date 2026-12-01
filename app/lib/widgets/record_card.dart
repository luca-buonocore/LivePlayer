import 'package:material_ui/material_ui.dart';

import '../core/theme.dart';
import '../data/db/database.dart';
import 'vinyl_disc.dart';

/// A small sleeve with its record peeking out to the right, for the Home.
/// The record slides further out on hover or press, and spins while that
/// album is playing. Fills the available width.
class RecordCard extends StatefulWidget {
  const RecordCard({
    super.key,
    required this.title,
    required this.subtitle,
    required this.sleeve,
    required this.labelSong,
    required this.onTap,
    this.onLongPress,
    this.spinning = false,
  });

  final String title;
  final String subtitle;

  /// The cover, drawn square at any size.
  final Widget sleeve;

  /// The song whose cover is the record label (null: plain label).
  final Song? labelSong;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final bool spinning;

  /// Space for the record on the right, as a fraction of the sleeve.
  static const room = 0.36;

  /// How far the record peeks out at rest and when pulled.
  static const _rest = 0.20;
  static const _pulled = 0.33;

  @override
  State<RecordCard> createState() => _RecordCardState();
}

class _RecordCardState extends State<RecordCard> {
  bool _hover = false;
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final out = (_hover || _pressed || widget.spinning) ? RecordCard._pulled : RecordCard._rest;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        onLongPress: widget.onLongPress,
        onSecondaryTap: widget.onLongPress,
        onTapDown: (_) => setState(() => _pressed = true),
        onTapUp: (_) => setState(() => _pressed = false),
        onTapCancel: () => setState(() => _pressed = false),
        child: LayoutBuilder(
          builder: (context, c) {
            final cover = c.maxWidth / (1 + RecordCard.room);
            final disc = cover * 0.94;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: c.maxWidth,
                  height: cover,
                  child: Stack(
                    clipBehavior: Clip.none,
                    children: [
                      AnimatedPositioned(
                        duration: const Duration(milliseconds: 380),
                        curve: Curves.easeOutCubic,
                        left: (cover - disc) / 2 + cover * out,
                        top: (cover - disc) / 2,
                        child: VinylDisc(
                          song: widget.labelSong,
                          size: disc,
                          spinning: widget.spinning,
                        ),
                      ),
                      Positioned(
                        left: 0,
                        top: 0,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(3),
                            boxShadow: [
                              BoxShadow(
                                color: Colors.black.withValues(alpha: 0.45),
                                blurRadius: 12,
                                offset: const Offset(4, 4),
                              ),
                            ],
                          ),
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(3),
                            child: SizedBox.square(
                              dimension: cover,
                              child: FittedBox(
                                fit: BoxFit.cover,
                                clipBehavior: Clip.hardEdge,
                                child: widget.sleeve,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  widget.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontFamily: LpFonts.display, fontWeight: FontWeight.w700),
                ),
                Text(
                  widget.subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: LpColors.textSecondary, fontSize: 12),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}
