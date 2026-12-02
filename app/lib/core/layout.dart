import 'package:material_ui/material_ui.dart';

/// From this width the app is laid out for a computer window: navigation on
/// the side, a full player bar at the bottom, pages in two columns.
const wideLayoutWidth = 900.0;

bool isWideLayout(BuildContext context) => MediaQuery.sizeOf(context).width >= wideLayoutWidth;

/// The most a list of rows (songs, playlists) gets across: longer rows are
/// hard to read and leave the actions far from the titles.
const maxListWidth = 820.0;

/// Keeps [child] at most [maxWidth] wide, in the middle.
class ReadableWidth extends StatelessWidget {
  const ReadableWidth({super.key, required this.child, this.maxWidth = maxListWidth});

  final Widget child;
  final double maxWidth;

  @override
  Widget build(BuildContext context) => Align(
    alignment: Alignment.topCenter,
    child: ConstrainedBox(
      constraints: BoxConstraints(maxWidth: maxWidth),
      child: SizedBox(width: double.infinity, child: child),
    ),
  );
}

/// A page made of a [header] (cover, title, buttons) and a list of [items]
/// (the songs). In a wide window they stand side by side, each scrolling on
/// its own, so the songs are not pushed below the fold; otherwise the header
/// scrolls away above the songs, as on a phone.
class TwoPaneList extends StatelessWidget {
  const TwoPaneList({super.key, required this.header, required this.items});

  final List<Widget> header;
  final List<Widget> items;

  /// The page width from which the two panes go side by side.
  static const sideBySide = 820.0;

  /// The width of the header pane.
  static const headerWidth = 400.0;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, c) {
      if (c.maxWidth < sideBySide) {
        return ListView(
          padding: const EdgeInsets.only(bottom: 16),
          children: [...header, ...items],
        );
      }
      return Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: headerWidth,
            child: ListView(padding: const EdgeInsets.fromLTRB(8, 8, 8, 24), children: header),
          ),
          Expanded(
            child: ReadableWidth(
              child: ListView(padding: const EdgeInsets.fromLTRB(0, 8, 16, 24), children: items),
            ),
          ),
        ],
      );
    },
  );
}
