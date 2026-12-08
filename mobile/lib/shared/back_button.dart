import 'package:flutter/material.dart';

import '../design/desk_backdrop.dart';
import '../design/desk_theme.dart';

/// Screen navigation only; date and pagination arrows keep their own styles.
class ZBackButton extends StatelessWidget {
  const ZBackButton({
    super.key,
    required this.onPressed,
    this.tooltip = 'Back',
    this.icon = const Icon(Icons.chevron_left),
    this.padding,
    this.branded = false,
  });

  final VoidCallback? onPressed;
  final String tooltip;
  final Widget icon;
  final EdgeInsetsGeometry? padding;

  /// Uses the header's azure outline and surface instead of the neutral line.
  final bool branded;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Center(
      child: IconButton(
        tooltip: tooltip,
        onPressed: onPressed,
        padding: padding,
        style: IconButton.styleFrom(
          backgroundColor: branded
              ? (dark ? const Color(0xFF0D1B24) : Colors.white)
              : null,
          side: BorderSide(
            color: branded
                ? ZBrand.azure.withValues(alpha: dark ? 0.34 : 0.26)
                : zLine(context),
          ),
          minimumSize: const Size(42, 42),
          shape: const CircleBorder(),
        ),
        icon: icon,
      ),
    );
  }
}

/// Outline for automatically supplied AppBar back arrows.
Widget zAutomaticBackIcon(BuildContext context) => Container(
  width: 42,
  height: 42,
  alignment: Alignment.center,
  decoration: BoxDecoration(
    shape: BoxShape.circle,
    border: Border.all(color: zLine(context)),
  ),
  child: Icon(
    Theme.of(context).platform == TargetPlatform.iOS
        ? Icons.arrow_back_ios_new
        : Icons.arrow_back,
    size: 20,
  ),
);

/// Dismiss control for full-screen pickers and sheets: the same 42px outlined
/// circle as the shell's menu button, with an X glyph.
class ZCloseButton extends StatelessWidget {
  const ZCloseButton({
    super.key,
    required this.onPressed,
    this.tooltip = 'Close',
    this.branded = false,
  });

  final VoidCallback? onPressed;
  final String tooltip;
  final bool branded;

  @override
  Widget build(BuildContext context) => ZBackButton(
    onPressed: onPressed,
    tooltip: tooltip,
    icon: const Icon(Icons.close, size: 20),
    branded: branded,
  );
}
