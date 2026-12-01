import 'package:material_ui/material_ui.dart';

import '../core/theme.dart';

class EmptyState extends StatelessWidget {
  const EmptyState({
    super.key,
    this.icon,
    this.iconWidget,
    required this.title,
    this.body,
    this.action,
  });

  final IconData? icon;

  /// Replaces [icon] (e.g. the logo).
  final Widget? iconWidget;
  final String title;
  final String? body;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            iconWidget ??
                Icon(icon ?? Icons.music_note_outlined, size: 56, color: LpColors.divider),
            const SizedBox(height: 16),
            Text(
              title,
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontFamily: LpFonts.display,
                fontSize: 17,
                fontWeight: FontWeight.w600,
                color: LpColors.textPrimary,
              ),
            ),
            if (body != null) ...[
              const SizedBox(height: 6),
              Text(
                body!,
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 15, color: LpColors.textSecondary),
              ),
            ],
            if (action != null) ...[const SizedBox(height: 20), action!],
          ],
        ),
      ),
    );
  }
}
