import 'package:flutter/material.dart';

import '../../design/desk_backdrop.dart';
import '../../design/desk_theme.dart';

import 'package:lucide_icons_flutter/lucide_icons.dart';

/// Bottom action for the GCForm-01 preview: signing only. Document actions
/// (share/download) live in the header menu, like the other record viewers.
class PreviewActionBar extends StatelessWidget {
  const PreviewActionBar({
    super.key,
    required this.canSign,
    required this.signed,
    required this.onSign,
  });

  final bool canSign;
  final bool signed;
  final VoidCallback onSign;

  @override
  Widget build(BuildContext context) {
    if (!canSign) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: dark
              ? const [Color(0xFF0B1411), Color(0xFF08131C)]
              : const [Color(0xFFFFFDF9), Color(0xFFF4F9FF)],
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ZHeaderRule(dark: dark, outline: theme.dividerColor),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
              child: SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: onSign,
                  icon: const Icon(LucideIcons.penLine, size: 18),
                  label: Text(signed ? 'Signature' : 'Sign'),
                  style: FilledButton.styleFrom(
                    backgroundColor: zLift(context, const Color(0xFF2563EB)),
                    foregroundColor: dark
                        ? const Color(0xFF06101F)
                        : Colors.white,
                    minimumSize: const Size(48, 48),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(16),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
