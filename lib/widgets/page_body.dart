import 'package:material_ui/material_ui.dart';

/// How wide a page's content gets on a wide window: the whole page. Kept
/// as a setting in one place in case a limit is wanted again.
const pageContentWidth = double.infinity;

/// [base] padding, widened on the right so content stays [maxWidth] wide
/// in a window of [width].
EdgeInsets readablePadding(
  double width,
  EdgeInsets base, {
  double maxWidth = pageContentWidth,
}) {
  final extra = width - maxWidth - base.horizontal;
  return extra > 0 ? base.copyWith(right: base.right + extra) : base;
}

/// A full-width scrolling page (content no wider than [pageContentWidth]).
class PageListView extends StatelessWidget {
  const PageListView({
    super.key,
    required this.children,
    this.padding = EdgeInsets.zero,
  });

  final List<Widget> children;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) => ListView(
      padding: readablePadding(constraints.maxWidth, padding),
      children: children,
    ),
  );
}

/// Windows narrower than this (phones) stack things that sit side by side
/// on a wider window.
const narrowWidth = 600.0;

/// True on a phone-sized window (see [narrowWidth]).
bool isNarrow(BuildContext context) =>
    MediaQuery.sizeOf(context).width < narrowWidth;

/// A list tile's icon buttons (call, email, …) on a phone: a row under the
/// tile's text, so the text keeps the tile's width. (On a wider window
/// they go in the tile's trailing spot.)
class TileActions extends StatelessWidget {
  const TileActions({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 4),
    // Lines the first icon up with the text above.
    child: Transform.translate(
      offset: const Offset(-8, 0),
      child: Row(mainAxisSize: MainAxisSize.min, children: children),
    ),
  );
}

/// A segmented button's label: one line, shrunk a little when the segments
/// don't fit across a phone screen (rather than wrapping).
class SegmentLabel extends StatelessWidget {
  const SegmentLabel(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => FittedBox(
    fit: BoxFit.scaleDown,
    child: Text(text, maxLines: 1, softWrap: false),
  );
}
