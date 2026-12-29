import 'package:flutter/material.dart';

/// Height of [PhotoToolbar] without the system's area below it, for a normal text size.
const double photoToolbarHeight = 64;

/// Width of a vertical [PhotoToolbar], without the system's area beside it. Always the same, so that the photos beside
/// it stay where they are when its buttons change.
const double verticalPhotoToolbarWidth = 96;

/// Whether toolbars lie at the end of the line, the right edge in most languages (NFR-16), where a screen that is wider than high has more room (3.6).
bool isToolbarBeside(BuildContext context) {
  final size = MediaQuery.sizeOf(context);
  return size.width > size.height;
}

/// Room of the system at the end of the line, such as for a camera cut-out.
double endPaddingOf(BuildContext context) {
  final padding = MediaQuery.paddingOf(context);
  return Directionality.of(context) == TextDirection.ltr ? padding.right : padding.left;
}

/// Lays a [toolbar] over the lower edge of a scrolling content, or beside it at the end of the line (3.6).
class ToolbarLayout extends StatelessWidget {
  /// Creates the layout.
  const ToolbarLayout({required this.toolbar, required this.builder, super.key});

  /// Builds the toolbar.
  final Widget Function(BuildContext context, {required bool isVertical}) toolbar;

  /// Builds the content. Its end needs a room of `bottomPadding`, so that it can be scrolled above the toolbar.
  final Widget Function(BuildContext context, double bottomPadding) builder;

  @override
  Widget build(BuildContext context) {
    final isBeside = isToolbarBeside(context);
    final padding = MediaQuery.paddingOf(context);
    final width = verticalPhotoToolbarWidth + endPaddingOf(context);
    // The same widgets in both cases, so that the content keeps its state when the phone is turned.
    return Stack(
      children: [
        PositionedDirectional(
          start: 0,
          top: 0,
          end: isBeside ? width : 0,
          bottom: 0,
          child: builder(context, padding.bottom + (isBeside ? 0 : photoToolbarHeight)),
        ),
        PositionedDirectional(
          start: isBeside ? null : 0,
          top: isBeside ? 0 : null,
          end: 0,
          bottom: 0,
          child: toolbar(context, isVertical: isBeside),
        ),
      ],
    );
  }
}

/// The half-transparent toolbar over an edge of the photos (6.5, 9.3).
class PhotoToolbar extends StatelessWidget {
  /// Creates a toolbar with [buttons], from the start of the line to its end.
  const PhotoToolbar({required this.buttons, this.isVertical = false, super.key});

  /// The buttons.
  final List<ToolbarButton> buttons;

  /// Whether it lies at the end of the line instead of the lower edge.
  final bool isVertical;

  @override
  Widget build(BuildContext context) {
    final isEndRight = Directionality.of(context) == TextDirection.ltr;
    return Material(
      color: Theme.of(context).colorScheme.surface.withValues(alpha: 0.8),
      child: SafeArea(
        top: isVertical,
        left: !isVertical || !isEndRight,
        right: !isVertical || isEndRight,
        child: isVertical ? _buildColumn() : _buildRow(),
      ),
    );
  }

  /// The first lines of the labels are aligned, so the icons stay in one line when some labels need two.
  Widget _buildRow() => ConstrainedBox(
    constraints: const BoxConstraints(minHeight: photoToolbarHeight),
    child: Center(
      heightFactor: 1,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.baseline,
        textBaseline: TextBaseline.alphabetic,
        children: [for (final button in buttons) Expanded(child: button)],
      ),
    ),
  );

  /// The buttons share the height. If it is too low for all, such as with large text, they can be scrolled.
  Widget _buildColumn() => SizedBox(
    width: verticalPhotoToolbarWidth,
    child: LayoutBuilder(
      builder: (context, box) => SingleChildScrollView(
        primary: false,
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: box.maxHeight),
          child: IntrinsicHeight(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [for (final button in buttons) Expanded(child: button)],
            ),
          ),
        ),
      ),
    ),
  );
}

/// A button with an icon and a small label below it (3.6).
class ToolbarButton extends StatelessWidget {
  /// Creates a button.
  const ToolbarButton({
    required this.label,
    required this.onPressed,
    this.icon,
    this.picture,
    this.onLongPress,
    this.description,
    super.key,
  });

  /// Picture of the button.
  final IconData? icon;

  /// A picture that is more than an icon, instead of [icon].
  final Widget? picture;

  /// Label below the picture.
  final String label;

  /// Spoken description with the state, if [label] does not say it (NFR-18).
  final String? description;

  /// Called on a tap. `null` greys the button out.
  final VoidCallback? onPressed;

  /// Called on a long press.
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    enabled: onPressed != null,
    label: description ?? label,
    excludeSemantics: true,
    onTap: onPressed,
    onLongPress: onLongPress,
    child: InkWell(
      onTap: onPressed,
      onLongPress: onLongPress,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 48),
        child: Opacity(
          opacity: onPressed == null ? 0.38 : 1,
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            mainAxisSize: MainAxisSize.min,
            children: [
              // Icons are text with a baseline of their own, which differs in a picture made of several. This box has
              // none, so that only the label counts.
              RotatedBox(quarterTurns: 0, child: picture ?? Icon(icon)),
              const SizedBox(height: 2),
              Padding(
                // Little room, so that long words of other languages fit on a narrow phone (NFR-15).
                padding: const EdgeInsets.symmetric(horizontal: 1),
                child: Text(
                  label,
                  style: Theme.of(context).textTheme.labelSmall,
                  textAlign: TextAlign.center,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}
