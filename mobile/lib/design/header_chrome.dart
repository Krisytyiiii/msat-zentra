import 'package:flutter/material.dart';

import 'desk_backdrop.dart';

/// Standard full-screen detail header with the workspace brand wash.
///
/// Keeps the screen's title, leading control and actions; only the surface and
/// the bottom hairline change, matching the persistent shell header.
AppBar zDetailAppBar(
  BuildContext context, {
  required Widget title,
  Widget? leading,
  List<Widget>? actions,
  bool centerTitle = true,
  Color? backgroundColor,
  Color? foregroundColor,
  double? toolbarHeight,
  double leadingWidth = 64,
  EdgeInsetsGeometry? actionsPadding,
  double? titleSpacing,
}) {
  final theme = Theme.of(context);
  final dark = theme.brightness == Brightness.dark;
  return AppBar(
    automaticallyImplyLeading: false,
    backgroundColor: backgroundColor ?? theme.scaffoldBackgroundColor,
    foregroundColor: foregroundColor ?? theme.colorScheme.onSurface,
    surfaceTintColor: Colors.transparent,
    elevation: 0,
    scrolledUnderElevation: 0,
    centerTitle: centerTitle,
    leadingWidth: leadingWidth,
    leading: leading,
    title: title,
    titleSpacing: titleSpacing,
    actionsPadding: actionsPadding,
    actions: actions,
    toolbarHeight: toolbarHeight,
    flexibleSpace: ZHeaderBackdrop(dark: dark),
    bottom: PreferredSize(
      preferredSize: const Size.fromHeight(1),
      child: ZHeaderRule(dark: dark, outline: theme.colorScheme.outline),
    ),
  );
}
