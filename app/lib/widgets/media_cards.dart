import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

import '../core/theme.dart';
import 'disk_cached_image.dart';

/// Network image with the brand placeholder while loading / on error.
class NetImage extends StatelessWidget {
  const NetImage(this.url, {super.key, this.size});
  final String? url;
  final double? size;

  @override
  Widget build(BuildContext context) {
    const placeholder = ColoredBox(
      color: LpColors.surfaceHigh,
      child: Center(child: Icon(Icons.music_note_outlined, color: LpColors.textSecondary)),
    );
    if (url == null) return SizedBox(width: size, height: size, child: placeholder);
    return Image(
      image: DiskCachedImage(url!),
      width: size,
      height: size,
      fit: BoxFit.cover,
      errorBuilder: (_, _, _) => SizedBox(width: size, height: size, child: placeholder),
    );
  }
}

/// Square cover with title and subtitle below.
class AlbumCard extends StatelessWidget {
  const AlbumCard({
    super.key,
    required this.title,
    required this.subtitle,
    required this.image,
    required this.onTap,
    this.onLongPress,
    this.width = 140,
  });

  final String title;
  final String subtitle;
  final Widget image;
  final VoidCallback onTap;

  /// Long press (or right click on PC), e.g. the album menu.
  final VoidCallback? onLongPress;

  /// Null: fill the available width (grids).
  final double? width;

  @override
  Widget build(BuildContext context) {
    final content = InkWell(
      onTap: onTap,
      onLongPress: onLongPress,
      onSecondaryTap: onLongPress,
      borderRadius: BorderRadius.circular(LpRadius.image),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AspectRatio(
            aspectRatio: 1,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(LpRadius.image),
              child: SizedBox.expand(
                child: FittedBox(fit: BoxFit.cover, clipBehavior: Clip.hardEdge, child: image),
              ),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontWeight: FontWeight.w600),
          ),
          Text(
            subtitle,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(color: LpColors.textSecondary, fontSize: 12),
          ),
        ],
      ),
    );
    return width == null ? content : SizedBox(width: width, child: content);
  }
}

/// Round artist picture with the name below.
class ArtistAvatar extends StatelessWidget {
  const ArtistAvatar({
    super.key,
    required this.name,
    required this.image,
    required this.onTap,
    this.subtitle,
    this.size = 104,
  });

  final String name;
  final String? subtitle;
  final Widget image;
  final VoidCallback onTap;
  final double size;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: size,
    child: InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(size / 2),
      child: Column(
        children: [
          ClipOval(
            child: SizedBox.square(
              dimension: size,
              child: FittedBox(fit: BoxFit.cover, clipBehavior: Clip.hardEdge, child: image),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: const TextStyle(fontWeight: FontWeight.w600),
          ),
          if (subtitle != null)
            Text(
              subtitle!,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: LpColors.textSecondary, fontSize: 12),
            ),
        ],
      ),
    ),
  );
}

/// Section title in the brand style (small caps, letter-spaced).
class SectionHeader extends StatelessWidget {
  const SectionHeader(this.text, {super.key, this.trailing});
  final String text;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 16, 8, 6),
    child: Row(
      children: [
        Expanded(
          child: Text(
            text.toUpperCase(),
            style: const TextStyle(
              fontFamily: LpFonts.display,
              fontSize: 12,
              fontWeight: FontWeight.w700,
              letterSpacing: 1.4,
              color: LpColors.textSecondary,
            ),
          ),
        ),
        ?trailing,
      ],
    ),
  );
}

/// Horizontal row of cards. On desktop the vertical mouse wheel scrolls it
/// sideways (and it can be dragged with the mouse, see LpScrollBehavior).
class HorizontalScroller extends StatefulWidget {
  const HorizontalScroller({super.key, required this.height, required this.children});
  final double height;
  final List<Widget> children;

  @override
  State<HorizontalScroller> createState() => _HorizontalScrollerState();
}

class _HorizontalScrollerState extends State<HorizontalScroller> {
  final _controller = ScrollController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _onSignal(PointerSignalEvent event) {
    if (event is! PointerScrollEvent || !_controller.hasClients) return;
    final delta = event.scrollDelta.dx != 0 ? event.scrollDelta.dx : event.scrollDelta.dy;
    final position = _controller.position;
    if (delta == 0 || position.maxScrollExtent <= 0) return;
    // Claim the wheel only while the row can still move that way, so the
    // page keeps scrolling vertically at either end.
    final atEnd = delta > 0 ? position.pixels >= position.maxScrollExtent : position.pixels <= 0;
    if (atEnd) return;
    GestureBinding.instance.pointerSignalResolver.register(event, (_) {
      _controller.jumpTo((position.pixels + delta).clamp(0.0, position.maxScrollExtent));
    });
  }

  @override
  Widget build(BuildContext context) => Listener(
    onPointerSignal: _onSignal,
    child: SizedBox(
      height: widget.height,
      child: ListView.separated(
        controller: _controller,
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
        itemCount: widget.children.length,
        separatorBuilder: (_, _) => const SizedBox(width: 12),
        itemBuilder: (_, i) => widget.children[i],
      ),
    ),
  );
}
