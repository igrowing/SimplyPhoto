import 'package:flutter/material.dart';

/// Height of [PhotoToolbar] without the system's area below it, for a normal text size.
const double photoToolbarHeight = 64;

/// The most a vertical [PhotoToolbar] takes, without the system's area beside it.
const double verticalPhotoToolbarWidth = 112;

/// The half-transparent toolbar over an edge of the photos (6.5, 9.3).
class PhotoToolbar extends StatelessWidget {
  /// Creates a toolbar with [buttons], from the start of the line to its end.
  const PhotoToolbar({required this.buttons, this.isVertical = false, super.key});

  /// The buttons.
  final List<ToolbarButton> buttons;

  /// Whether it lies at the right edge instead of the lower one.
  final bool isVertical;

  @override
  Widget build(BuildContext context) => Material(
    color: Theme.of(context).colorScheme.surface.withValues(alpha: 0.8),
    child: SafeArea(
      top: isVertical,
      left: !isVertical,
      child: ConstrainedBox(
        constraints: isVertical
            ? const BoxConstraints(minWidth: photoToolbarHeight + 16, maxWidth: verticalPhotoToolbarWidth)
            : const BoxConstraints(minHeight: photoToolbarHeight),
        child: Flex(
          direction: isVertical ? Axis.vertical : Axis.horizontal,
          children: [for (final button in buttons) Expanded(child: button)],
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
              picture ?? Icon(icon),
              const SizedBox(height: 2),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4),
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
