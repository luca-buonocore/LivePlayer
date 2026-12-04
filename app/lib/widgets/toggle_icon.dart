import 'package:material_ui/material_ui.dart';

import '../core/theme.dart';
import 'lp_icons.dart';

/// The icon of a mode that is on or off (shuffle, repeat): grey and dim
/// when off; the app's red, with a small mark under it, when on.
class ToggleIcon extends StatelessWidget {
  const ToggleIcon(this.glyph, {super.key, required this.on, this.size});

  final LpGlyph glyph;
  final bool on;
  final double? size;

  static final off = LpColors.textSecondary.withValues(alpha: 0.45);

  @override
  Widget build(BuildContext context) {
    final s = size ?? IconTheme.of(context).size ?? 24;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(height: s * 0.2),
        LpIcon(
          glyph,
          size: s,
          color: on ? LpColors.accentBright : off,
          label: on ? LpColors.textPrimary : off,
        ),
        SizedBox(height: s * 0.08),
        AnimatedOpacity(
          duration: const Duration(milliseconds: 150),
          opacity: on ? 1 : 0,
          child: SizedBox.square(
            dimension: (s * 0.12).clamp(3, 5),
            child: const ColoredBox(color: LpColors.accentBright),
          ),
        ),
      ],
    );
  }
}
