// In-app reader for the school's Terms of Use and Privacy Policy. The web
// serves `/terms` and `/privacy`; the native app has no web host configured, so
// the same copy lives in `legal_docs.dart` and renders in the auth flow's
// light/dark desk language.

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../design/card_chrome.dart';
import 'auth_flow_ui.dart';
import 'legal_docs.dart';

class LegalPage extends StatelessWidget {
  const LegalPage({super.key, required this.doc});

  final LegalDoc doc;

  void _back(BuildContext context) {
    if (context.canPop()) {
      context.pop();
    } else {
      context.go('/login');
    }
  }

  @override
  Widget build(BuildContext context) {
    return AuthFlowScaffold(
      centerContent: true,
      // Resolve the colors inside the auth theme the scaffold installs.
      child: Builder(builder: _body),
    );
  }

  Widget _body(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final bodyStyle = TextStyle(
      color: colors.onSurfaceVariant,
      fontSize: 13,
      height: 1.6,
    );
    final sectionTitleStyle = theme.textTheme.titleSmall?.copyWith(
      color: colors.onSurface,
      fontSize: 15,
      fontWeight: FontWeight.w700,
      letterSpacing: -0.2,
    );
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 720),
        child: ZBrandIdentityPanel(
          padding: const EdgeInsets.fromLTRB(20, 18, 20, 22),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              AuthBrandHeader(onBack: () => _back(context)),
              const SizedBox(height: 28),
              AuthEyebrow(text: doc.eyebrow),
              const SizedBox(height: 6),
              Text(
                doc.title,
                style: theme.textTheme.headlineSmall?.copyWith(
                  fontSize: 28,
                  fontWeight: FontWeight.w700,
                  letterSpacing: -0.8,
                  color: colors.onSurface,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                doc.intro,
                style: TextStyle(
                  color: colors.onSurfaceVariant,
                  fontSize: 13,
                  height: 1.55,
                ),
              ),
              const SizedBox(height: 10),
              Text(
                'Last updated ${doc.updated}',
                style: TextStyle(
                  color: colors.onSurfaceVariant,
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                ),
              ),
              const SizedBox(height: 18),
              Divider(color: colors.outline),
              const SizedBox(height: 20),
              for (final section in doc.sections) ...[
                Text(section.title, style: sectionTitleStyle),
                const SizedBox(height: 8),
                for (final block in section.blocks) ...[
                  _block(context, block, bodyStyle),
                  const SizedBox(height: 10),
                ],
                const SizedBox(height: 10),
              ],
              Divider(color: colors.outline),
              const SizedBox(height: 14),
              Text(
                'Questions about this document can be raised with the school '
                'ICT office or the Office of the Principal.',
                style: bodyStyle,
              ),
              const SizedBox(height: 4),
              TextButton.icon(
                key: const Key('legal-open-other'),
                onPressed: () => context.push(
                  doc.kind == LegalKind.privacy
                      ? '/legal/terms'
                      : '/legal/privacy',
                ),
                style: TextButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  minimumSize: const Size(0, 40),
                ),
                icon: const Icon(Icons.open_in_new, size: 15),
                label: Text('Read the ${doc.otherLabel}'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _block(BuildContext context, LegalBlock block, TextStyle bodyStyle) {
    final colors = Theme.of(context).colorScheme;
    switch (block) {
      case LegalParagraph(:final text):
        return Text.rich(
          _spans(context, text, bodyStyle),
          textAlign: TextAlign.start,
        );
      case LegalBullets(:final items):
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (var i = 0; i < items.length; i++)
              Padding(
                padding: EdgeInsets.only(bottom: i == items.length - 1 ? 0 : 8),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(top: 7),
                      child: Container(
                        width: 4,
                        height: 4,
                        decoration: BoxDecoration(
                          color: colors.primary,
                          shape: BoxShape.circle,
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text.rich(
                        _spans(context, items[i], bodyStyle),
                        textAlign: TextAlign.start,
                      ),
                    ),
                  ],
                ),
              ),
          ],
        );
    }
  }

  /// Renders `**bold**` runs inside the copied document text.
  TextSpan _spans(BuildContext context, String text, TextStyle bodyStyle) {
    final colors = Theme.of(context).colorScheme;
    final spans = <TextSpan>[];
    var start = 0;
    while (start < text.length) {
      final open = text.indexOf('**', start);
      final close = open < 0 ? -1 : text.indexOf('**', open + 2);
      if (open < 0 || close < 0) {
        spans.add(TextSpan(text: text.substring(start)));
        break;
      }
      if (open > start) {
        spans.add(TextSpan(text: text.substring(start, open)));
      }
      spans.add(
        TextSpan(
          text: text.substring(open + 2, close),
          style: TextStyle(
            color: colors.onSurface,
            fontWeight: FontWeight.w600,
          ),
        ),
      );
      start = close + 2;
    }
    return TextSpan(style: bodyStyle, children: spans);
  }
}

/// The sign-in consent line from the web: one sentence that opens either
/// document. Links sit inline as widget spans so the sentence can wrap at any
/// width while each link stays individually tappable.
class LegalConsentLine extends StatelessWidget {
  const LegalConsentLine({super.key, this.onTerms, this.onPrivacy});

  final VoidCallback? onTerms;
  final VoidCallback? onPrivacy;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final base = TextStyle(
      color: colors.onSurfaceVariant,
      fontSize: 12,
      height: 1.5,
    );
    final link = base.copyWith(
      color: colors.primary,
      fontWeight: FontWeight.w600,
    );
    return Text.rich(
      TextSpan(
        children: [
          const TextSpan(text: 'By signing in you agree to the '),
          _inlineLink('Terms of Use', const Key('legal-terms'), link, onTerms),
          const TextSpan(text: ' and '),
          _inlineLink(
            'Privacy Policy',
            const Key('legal-privacy'),
            link,
            onPrivacy,
          ),
          const TextSpan(text: '.'),
        ],
      ),
      textAlign: TextAlign.center,
      style: base,
    );
  }

  WidgetSpan _inlineLink(
    String label,
    Key key,
    TextStyle style,
    VoidCallback? onTap,
  ) {
    return WidgetSpan(
      alignment: PlaceholderAlignment.baseline,
      baseline: TextBaseline.alphabetic,
      child: Semantics(
        link: true,
        child: GestureDetector(
          key: key,
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: Text(label, style: style),
        ),
      ),
    );
  }
}
