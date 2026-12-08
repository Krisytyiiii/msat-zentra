import 'package:flutter/material.dart';

import 'desk_backdrop.dart';

/// The subtle brand wash used by identity/hero cards.
BoxDecoration zBrandCardDecoration(BuildContext context, {double radius = 16}) {
  final dark = Theme.of(context).brightness == Brightness.dark;
  return BoxDecoration(
    gradient: LinearGradient(
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
      colors: dark
          ? const [Color(0xFF0D1A16), Color(0xFF0A1520)]
          : const [Color(0xFFFFF9F0), Color(0xFFF4F9FF)],
    ),
    borderRadius: BorderRadius.circular(radius),
    border: Border.all(
      color: dark
          ? ZBrand.azure.withValues(alpha: 0.28)
          : const Color(0xFFD9E7F7),
    ),
  );
}

/// A lightly brand-washed card for identity rows and learner headers.
class ZBrandIdentityPanel extends StatelessWidget {
  const ZBrandIdentityPanel({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(12),
  });

  final Widget child;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    padding: padding,
    decoration: zBrandCardDecoration(context),
    child: child,
  );
}
