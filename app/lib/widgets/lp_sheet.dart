import 'package:material_ui/material_ui.dart';

import '../app.dart' show lastPointerDown;
import '../core/layout.dart';
import '../core/theme.dart';

/// One thing to do in an action menu (song, album, playlist).
class LpAction {
  const LpAction({
    required this.icon,
    required this.label,
    required this.onTap,
    this.subtitle,
    this.danger = false,
  });

  final Widget icon;
  final String label;
  final String? subtitle;

  /// Runs after the menu has closed.
  final VoidCallback onTap;

  /// Destructive (delete): drawn in red.
  final bool danger;
}

/// The actions on a song, album or playlist. On a phone a sheet from the
/// bottom, every action a row. In a computer window a box in the middle: the
/// cover, the [primary] actions as large buttons, then the other [actions]
/// as rows.
Future<void> showLpActions(
  BuildContext context, {
  required Widget Function(double size) cover,
  required String title,
  required String subtitle,
  List<LpAction> primary = const [],
  required List<LpAction> actions,
}) {
  if (isWideLayout(context)) {
    return _showBox<void>(
      context,
      (dialog) => _ActionsDialog(
        cover: cover,
        title: title,
        subtitle: subtitle,
        primary: primary,
        actions: actions,
      ),
    );
  }
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: false,
    builder: (sheet) => SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(sheet).height * 0.85),
        child: ListView(
          shrinkWrap: true,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 8, bottom: 4),
              child: Center(
                child: Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: LpColors.textSecondary,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
            ),
            ListTile(
              visualDensity: const VisualDensity(vertical: -2),
              minVerticalPadding: 4,
              leading: cover(44),
              title: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
              subtitle: Text(subtitle, maxLines: 1, overflow: TextOverflow.ellipsis),
            ),
            const Divider(height: 1),
            for (final a in [...primary, ...actions]) _ActionRow(action: a, menu: sheet),
          ],
        ),
      ),
    ),
  );
}

/// A choice list with a [title] (add to a playlist, sort...). On a phone a
/// sheet from the bottom; in a computer window a box in the middle. [builder]
/// returns the rows; close it with Navigator.pop on its own context.
Future<T?> showLpSheet<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  String? title,
  bool isScrollControlled = false,
}) {
  if (!isWideLayout(context)) {
    return showModalBottomSheet<T>(
      context: context,
      isScrollControlled: isScrollControlled,
      builder: builder,
    );
  }
  return _showBox<T>(
    context,
    (dialog) => _LpDialog(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (title != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 20, 16, 8),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      title,
                      style: const TextStyle(
                        fontFamily: LpFonts.display,
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  const _CloseButton(),
                ],
              ),
            ),
          Flexible(child: Builder(builder: builder)),
        ],
      ),
    ),
  );
}

/// Opens a box in the middle of the page it was asked from: the area of the
/// records, not the whole window (the side bar and the player bar stay
/// clear), over a dark veil. It grows out of the button that opened it (the
/// last click, if just now) and settles in the middle, while the veil
/// darkens.
Future<T?> _showBox<T>(BuildContext context, WidgetBuilder builder) {
  // Where the button is, as a point of the area the box opens in.
  var origin = Alignment.center;
  final click = lastPointerDown;
  final area = Navigator.of(context).context.findRenderObject() as RenderBox?;
  if (click != null &&
      area != null &&
      area.hasSize &&
      DateTime.now().difference(click.time) < const Duration(seconds: 2)) {
    final p = area.globalToLocal(click.at);
    origin = Alignment(
      (p.dx / area.size.width * 2 - 1).clamp(-1.0, 1.0),
      (p.dy / area.size.height * 2 - 1).clamp(-1.0, 1.0),
    );
  }
  return showGeneralDialog<T>(
    context: context,
    useRootNavigator: false,
    barrierDismissible: true,
    barrierLabel: 'Chiudi',
    barrierColor: Colors.black.withValues(alpha: 0.78),
    transitionDuration: const Duration(milliseconds: 340),
    pageBuilder: (context, _, _) => Builder(builder: builder),
    transitionBuilder: (context, animation, _, child) {
      final curved = CurvedAnimation(
        parent: animation,
        curve: Curves.easeOutCubic,
        reverseCurve: Curves.easeInCubic,
      );
      return FadeTransition(
        opacity: CurvedAnimation(parent: animation, curve: const Interval(0, 0.5)),
        child: ScaleTransition(
          alignment: origin,
          scale: Tween(begin: 0.05, end: 1.0).animate(curved),
          child: child,
        ),
      );
    },
  );
}

/// The box in the middle of the page: square, like the rest of the app.
class _LpDialog extends StatelessWidget {
  const _LpDialog({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => Dialog(
    backgroundColor: LpColors.surface,
    surfaceTintColor: Colors.transparent,
    insetPadding: const EdgeInsets.all(32),
    shape: const RoundedRectangleBorder(side: BorderSide(color: LpColors.divider)),
    clipBehavior: Clip.antiAlias,
    child: ConstrainedBox(
      constraints: BoxConstraints(
        maxWidth: 460,
        maxHeight: MediaQuery.sizeOf(context).height * 0.85,
      ),
      // The sheets' SafeArea has nothing to keep clear of here.
      child: MediaQuery.removePadding(
        context: context,
        removeTop: true,
        removeBottom: true,
        child: child,
      ),
    ),
  );
}

class _CloseButton extends StatelessWidget {
  const _CloseButton();

  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: 'Chiudi',
    icon: const Icon(Icons.close, size: 20, color: LpColors.textSecondary),
    onPressed: () => Navigator.pop(context),
  );
}

class _ActionsDialog extends StatelessWidget {
  const _ActionsDialog({
    required this.cover,
    required this.title,
    required this.subtitle,
    required this.primary,
    required this.actions,
  });

  final Widget Function(double size) cover;
  final String title;
  final String subtitle;
  final List<LpAction> primary;
  final List<LpAction> actions;

  @override
  Widget build(BuildContext context) => _LpDialog(
    child: SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 12),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              cover(84),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontFamily: LpFonts.display,
                        fontSize: 19,
                        fontWeight: FontWeight.w700,
                        height: 1.2,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: LpColors.textSecondary),
                    ),
                  ],
                ),
              ),
              const Align(alignment: Alignment.topRight, child: _CloseButton()),
            ],
          ),
          if (primary.isNotEmpty) ...[
            const SizedBox(height: 18),
            // All as tall as the one with the longest label.
            IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final (i, a) in primary.indexed) ...[
                    if (i > 0) const SizedBox(width: 8),
                    Expanded(
                      child: _BigButton(action: a, menu: context),
                    ),
                  ],
                ],
              ),
            ),
          ],
          if (actions.isNotEmpty) ...[
            const SizedBox(height: 10),
            for (final a in actions) _ActionRow(action: a, menu: context, inDialog: true),
          ],
        ],
      ),
    ),
  );
}

/// A main action: icon over label, in a bordered tile.
class _BigButton extends StatelessWidget {
  const _BigButton({required this.action, required this.menu});

  final LpAction action;
  final BuildContext menu;

  @override
  Widget build(BuildContext context) {
    final color = action.danger ? Colors.redAccent : LpColors.textPrimary;
    return Material(
      color: LpColors.surfaceHigh,
      shape: const RoundedRectangleBorder(side: BorderSide(color: LpColors.divider)),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () {
          Navigator.pop(menu);
          action.onTap();
        },
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 6),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              IconTheme.merge(
                data: IconThemeData(size: 24, color: color),
                child: action.icon,
              ),
              const SizedBox(height: 8),
              Text(
                action.label,
                textAlign: TextAlign.center,
                maxLines: 2,
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: color),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ActionRow extends StatelessWidget {
  const _ActionRow({required this.action, required this.menu, this.inDialog = false});

  final LpAction action;
  final BuildContext menu;
  final bool inDialog;

  @override
  Widget build(BuildContext context) {
    final color = action.danger ? Colors.redAccent : null;
    return ListTile(
      contentPadding: inDialog ? const EdgeInsets.symmetric(horizontal: 8) : null,
      leading: IconTheme.merge(
        data: IconThemeData(color: color),
        child: action.icon,
      ),
      title: Text(action.label, style: color == null ? null : TextStyle(color: color)),
      subtitle: action.subtitle == null
          ? null
          : Text(action.subtitle!, maxLines: 1, overflow: TextOverflow.ellipsis),
      onTap: () {
        Navigator.pop(menu);
        action.onTap();
      },
    );
  }
}
