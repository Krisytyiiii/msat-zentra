import 'package:flutter/material.dart';

import 'desk_backdrop.dart';

/// The rounded, brand-washed surface used by draggable record sheets.
class ZBrandedDetailSheet extends StatelessWidget {
  const ZBrandedDetailSheet({
    super.key,
    required this.height,
    required this.child,
  });

  final double height;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    return ClipRRect(
      borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
      child: SizedBox(
        height: height,
        child: Stack(
          children: [
            const Positioned.fill(
              child: ZDeskBackdrop(child: SizedBox.expand()),
            ),
            Positioned.fill(top: 22, child: SafeArea(child: child)),
            Positioned(
              top: 8,
              left: 0,
              right: 0,
              child: IgnorePointer(
                child: Center(
                  child: Container(
                    width: 42,
                    height: 4,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(99),
                      gradient: LinearGradient(
                        colors: [
                          ZBrand.amber.withValues(alpha: dark ? 0.80 : 0.92),
                          ZBrand.azure.withValues(alpha: 0.92),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
            Positioned(
              top: 18,
              left: 0,
              right: 0,
              child: IgnorePointer(
                child: ZHeaderRule(
                  dark: dark,
                  outline: theme.colorScheme.outline,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Opens a draggable detail sheet on the branded sheet surface.
Future<T?> showZDetailSheet<T>(
  BuildContext context, {
  required WidgetBuilder builder,
  double heightFactor = 0.5,
  ThemeData? theme,
  bool avoidKeyboard = false,
  bool isDismissible = true,
  bool enableDrag = true,
  Color? barrierColor,
}) {
  final media = MediaQuery.of(context);
  final height = media.size.height * heightFactor;
  final resolved = theme ?? Theme.of(context);
  return showModalBottomSheet<T>(
    context: context,
    isScrollControlled: true,
    isDismissible: isDismissible,
    enableDrag: enableDrag,
    barrierColor: barrierColor,
    showDragHandle: false,
    backgroundColor: Colors.transparent,
    elevation: 0,
    constraints: BoxConstraints(
      // An input sheet is lifted above the keyboard, so the route has to allow
      // the extra inset on top of the sheet's own height.
      maxHeight: avoidKeyboard ? media.size.height : height,
    ),
    builder: (sheetContext) {
      final sheet = ZBrandedDetailSheet(
        height: height,
        child: Builder(builder: builder),
      );
      return Theme(
        data: resolved,
        child: avoidKeyboard
            ? AnimatedPadding(
                duration: const Duration(milliseconds: 160),
                curve: Curves.easeOut,
                padding: EdgeInsets.only(
                  bottom: MediaQuery.viewInsetsOf(sheetContext).bottom,
                ),
                child: sheet,
              )
            : sheet,
      );
    },
  );
}
