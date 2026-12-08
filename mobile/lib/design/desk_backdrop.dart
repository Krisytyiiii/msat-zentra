import 'dart:math' as math;

import 'package:flutter/material.dart';

/// The login mark's palette: deep navy, azure, amber and the sky tint the
/// Bama mascot shares. Values are sampled from `assets/zentra-nobg.png` and
/// `assets/mascots/bama-v2-nobg.png` so a desk backdrop always matches them.
abstract class ZBrand {
  static const navy = Color(0xFF002040);
  static const navyDeep = Color(0xFF001430);
  static const azure = Color(0xFF0080F0);
  static const azureDeep = Color(0xFF0040A8);
  static const sky = Color(0xFFC1D4F3);
  static const amber = Color(0xFFF88800);
}

/// A modern, static desk backdrop built from the brand mark: soft aurora
/// washes, the logo's orbit rings and a faint dot grid.
///
/// It is decoration only — no taps, semantics, animation or repaints — and it
/// follows the app Appearance setting so cards keep their own surfaces.
class ZDeskBackdrop extends StatelessWidget {
  const ZDeskBackdrop({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Stack(
      fit: StackFit.expand,
      children: [
        Positioned.fill(
          child: IgnorePointer(
            child: RepaintBoundary(
              child: CustomPaint(
                key: const ValueKey('desk-backdrop'),
                painter: _DeskBackdropPainter(dark: dark),
              ),
            ),
          ),
        ),
        child,
      ],
    );
  }
}

/// The staff header's brand wash: the same amber/azure palette as the desk
/// backdrop, calibrated for the 72px toolbar. Decoration only — it sits behind
/// the menu, search field and profile avatar.
class ZHeaderBackdrop extends StatelessWidget {
  const ZHeaderBackdrop({super.key, required this.dark});

  final bool dark;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: SizedBox.expand(
      child: CustomPaint(
        key: const ValueKey('desk-header-backdrop'),
        painter: _HeaderBackdropPainter(dark: dark),
      ),
    ),
  );
}

/// The 1px brand rule under a staff header: neutral at the ends, amber and
/// azure through the middle.
class ZHeaderRule extends StatelessWidget {
  const ZHeaderRule({super.key, required this.dark, required this.outline});

  final bool dark;
  final Color outline;

  @override
  Widget build(BuildContext context) => Container(
    height: 1,
    decoration: BoxDecoration(
      gradient: LinearGradient(
        colors: [
          outline,
          ZBrand.amber.withValues(alpha: dark ? 0.32 : 0.28),
          ZBrand.azure.withValues(alpha: dark ? 0.38 : 0.32),
          outline,
        ],
        stops: const [0, 0.25, 0.75, 1],
      ),
    ),
  );
}

class _HeaderBackdropPainter extends CustomPainter {
  const _HeaderBackdropPainter({required this.dark});

  final bool dark;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final rect = Offset.zero & size;

    // Warm amber at the menu edge, clean paper through the search lane and
    // cool azure around the profile avatar.
    canvas.drawRect(
      rect,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.centerLeft,
          end: Alignment.centerRight,
          colors: dark
              ? const [Color(0xFF0A1018), Color(0xFF0B1411), Color(0xFF07131C)]
              : const [Color(0xFFFFF8EF), Color(0xFFFFFFFF), Color(0xFFF2F8FF)],
          stops: const [0, 0.52, 1],
        ).createShader(rect),
    );

    _glow(
      canvas,
      center: Offset(w * 1.02, h * 0.18),
      radius: w * 0.42,
      colors: [
        ZBrand.azure.withValues(alpha: dark ? 0.22 : 0.13),
        ZBrand.azure.withValues(alpha: 0),
      ],
    );
    _glow(
      canvas,
      center: Offset(-w * 0.04, h * 1.05),
      radius: w * 0.34,
      colors: [
        ZBrand.amber.withValues(alpha: dark ? 0.09 : 0.12),
        ZBrand.amber.withValues(alpha: 0),
      ],
    );

    // One short piece of the logo's orbit in each end of the toolbar.
    final right = Offset(w * 1.02, h * 0.55);
    _ring(
      canvas,
      center: right,
      radius: w * 0.17,
      color: ZBrand.azure.withValues(alpha: dark ? 0.34 : 0.20),
      dashed: true,
    );
    _arc(
      canvas,
      center: right,
      radius: w * 0.27,
      color: ZBrand.amber.withValues(alpha: dark ? 0.24 : 0.16),
      start: math.pi * 0.70,
      sweep: math.pi * 0.45,
    );
    _arc(
      canvas,
      center: Offset(-w * 0.02, h * 0.55),
      radius: w * 0.16,
      color: ZBrand.azure.withValues(alpha: dark ? 0.24 : 0.14),
      start: -math.pi * 0.35,
      sweep: math.pi * 0.5,
    );
  }

  void _glow(
    Canvas canvas, {
    required Offset center,
    required double radius,
    required List<Color> colors,
  }) {
    final paint = Paint()
      ..shader = RadialGradient(colors: colors)
          .createShader(Rect.fromCircle(center: center, radius: radius));
    canvas.drawCircle(center, radius, paint);
  }

  void _ring(
    Canvas canvas, {
    required Offset center,
    required double radius,
    required Color color,
    bool dashed = false,
  }) {
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.1
      ..strokeCap = StrokeCap.round
      ..color = color;
    if (!dashed) {
      canvas.drawCircle(center, radius, paint);
      return;
    }
    final path = Path()
      ..addOval(Rect.fromCircle(center: center, radius: radius));
    for (final metric in path.computeMetrics()) {
      var distance = 0.0;
      while (distance < metric.length) {
        final next = math.min(distance + 5, metric.length);
        canvas.drawPath(metric.extractPath(distance, next), paint);
        distance = next + 9;
      }
    }
  }

  void _arc(
    Canvas canvas, {
    required Offset center,
    required double radius,
    required Color color,
    required double start,
    required double sweep,
  }) {
    canvas.drawArc(
      Rect.fromCircle(center: center, radius: radius),
      start,
      sweep,
      false,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2
        ..strokeCap = StrokeCap.round
        ..color = color,
    );
  }

  @override
  bool shouldRepaint(covariant _HeaderBackdropPainter oldDelegate) =>
      oldDelegate.dark != dark;
}

class _DeskBackdropPainter extends CustomPainter {
  const _DeskBackdropPainter({required this.dark});

  final bool dark;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final rect = Offset.zero & size;

    // Base canvas: white to a cool paper wash in light, the workspace ink to a
    // navy/amber night wash in dark.
    canvas.drawRect(
      rect,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: dark
              ? const [
                  Color(0xFF0B1411),
                  Color(0xFF071019),
                  Color(0xFF050807),
                  Color(0xFF0B0803),
                ]
              : const [Color(0xFFFFFBF5), Color(0xFFF4F9FF), Color(0xFFFFFAF2)],
          stops: dark ? const [0, 0.42, 0.72, 1] : const [0, 0.55, 1],
        ).createShader(rect),
    );

    // Aurora washes. The azure sits behind the header, the amber warms the
    // welcome area and the deep wash anchors the lower corner.
    _glow(
      canvas,
      center: Offset(w * 1.02, -h * 0.02),
      radius: w * 0.92,
      colors: [
        ZBrand.azure.withValues(alpha: dark ? 0.26 : 0.19),
        ZBrand.azure.withValues(alpha: dark ? 0.09 : 0.06),
        ZBrand.azure.withValues(alpha: 0),
      ],
      stops: const [0, 0.52, 1],
    );
    _glow(
      canvas,
      center: Offset(-w * 0.08, h * 0.30),
      radius: w * 0.78,
      colors: [
        ZBrand.amber.withValues(alpha: dark ? 0.18 : 0.16),
        ZBrand.amber.withValues(alpha: dark ? 0.06 : 0.05),
        ZBrand.amber.withValues(alpha: 0),
      ],
      stops: const [0, 0.55, 1],
    );
    _glow(
      canvas,
      center: Offset(w * 0.94, h * 0.88),
      radius: w * 0.82,
      colors: [
        (dark ? ZBrand.azureDeep : ZBrand.navy).withValues(
          alpha: dark ? 0.30 : 0.07,
        ),
        (dark ? ZBrand.azureDeep : ZBrand.navy).withValues(
          alpha: dark ? 0.10 : 0.02,
        ),
        (dark ? ZBrand.azureDeep : ZBrand.navy).withValues(alpha: 0),
      ],
      stops: const [0, 0.55, 1],
    );

    // The logo's orbit: three rings leaving the top-right corner, one dashed,
    // plus a warmer short arc that echoes the star.
    final orbitCenter = Offset(w * 0.98, h * 0.06);
    _ring(
      canvas,
      center: orbitCenter,
      radius: w * 0.36,
      color: ZBrand.azure.withValues(alpha: dark ? 0.30 : 0.16),
      dashed: true,
    );
    _ring(
      canvas,
      center: orbitCenter,
      radius: w * 0.55,
      color: (dark ? ZBrand.sky : ZBrand.navy).withValues(
        alpha: dark ? 0.10 : 0.08,
      ),
    );
    _arc(
      canvas,
      center: orbitCenter,
      radius: w * 0.72,
      color: ZBrand.amber.withValues(alpha: dark ? 0.28 : 0.15),
      start: math.pi * 0.62,
      sweep: math.pi * 0.58,
    );

    // A second, quieter orbit in the lower corner keeps the page balanced.
    final lowerCenter = Offset(-w * 0.12, h * 0.92);
    _ring(
      canvas,
      center: lowerCenter,
      radius: w * 0.34,
      color: (dark ? ZBrand.sky : ZBrand.navy).withValues(
        alpha: dark ? 0.08 : 0.06,
      ),
    );
    _arc(
      canvas,
      center: lowerCenter,
      radius: w * 0.50,
      color: ZBrand.amber.withValues(alpha: dark ? 0.22 : 0.12),
      start: -math.pi * 0.38,
      sweep: math.pi * 0.5,
    );

    // A faint dot grid fades the composition into the content.
    _dotGrid(canvas, size);

    // Two tiny stars from the mark.
    _sparkle(
      canvas,
      center: Offset(w * 0.86, h * 0.10),
      radius: 7,
      color: ZBrand.amber.withValues(alpha: dark ? 0.55 : 0.38),
    );
    _sparkle(
      canvas,
      center: Offset(w * 0.75, h * 0.23),
      radius: 4.5,
      color: ZBrand.azure.withValues(alpha: dark ? 0.45 : 0.28),
    );
  }

  void _glow(
    Canvas canvas, {
    required Offset center,
    required double radius,
    required List<Color> colors,
    required List<double> stops,
  }) {
    final paint = Paint()
      ..shader = RadialGradient(
        colors: colors,
        stops: stops,
      ).createShader(Rect.fromCircle(center: center, radius: radius));
    canvas.drawCircle(center, radius, paint);
  }

  void _ring(
    Canvas canvas, {
    required Offset center,
    required double radius,
    required Color color,
    bool dashed = false,
  }) {
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2
      ..strokeCap = StrokeCap.round
      ..color = color;
    final bounds = Rect.fromCircle(center: center, radius: radius);
    if (!dashed) {
      canvas.drawCircle(center, radius, paint);
      return;
    }
    final path = Path()..addOval(bounds);
    for (final metric in path.computeMetrics()) {
      var distance = 0.0;
      while (distance < metric.length) {
        final next = math.min(distance + 5, metric.length);
        canvas.drawPath(metric.extractPath(distance, next), paint);
        distance = next + 9;
      }
    }
  }

  void _arc(
    Canvas canvas, {
    required Offset center,
    required double radius,
    required Color color,
    required double start,
    required double sweep,
  }) {
    canvas.drawArc(
      Rect.fromCircle(center: center, radius: radius),
      start,
      sweep,
      false,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.4
        ..strokeCap = StrokeCap.round
        ..color = color,
    );
  }

  void _dotGrid(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = (dark ? Colors.white : ZBrand.navy).withValues(
        alpha: dark ? 0.075 : 0.07,
      );
    const spacing = 24.0;
    final maxY = math.min(size.height * 0.62, 520.0);
    for (var y = spacing * 0.75; y < maxY; y += spacing) {
      for (var x = spacing * 0.75; x < size.width; x += spacing) {
        canvas.drawCircle(Offset(x, y), 1.1, paint);
      }
    }
  }

  void _sparkle(
    Canvas canvas, {
    required Offset center,
    required double radius,
    required Color color,
  }) {
    final r = radius;
    final path = Path()
      ..moveTo(center.dx, center.dy - r)
      ..quadraticBezierTo(
        center.dx + r * 0.18,
        center.dy - r * 0.18,
        center.dx + r,
        center.dy,
      )
      ..quadraticBezierTo(
        center.dx + r * 0.18,
        center.dy + r * 0.18,
        center.dx,
        center.dy + r,
      )
      ..quadraticBezierTo(
        center.dx - r * 0.18,
        center.dy + r * 0.18,
        center.dx - r,
        center.dy,
      )
      ..quadraticBezierTo(
        center.dx - r * 0.18,
        center.dy - r * 0.18,
        center.dx,
        center.dy - r,
      )
      ..close();
    canvas.drawPath(path, Paint()..color = color);
  }

  @override
  bool shouldRepaint(covariant _DeskBackdropPainter oldDelegate) =>
      oldDelegate.dark != dark;
}

/// A circular avatar wrapped in the brand's amber→azure ring.
class ZAvatarRing extends StatelessWidget {
  const ZAvatarRing({
    super.key,
    required this.child,
    required this.background,
    this.ring = 2,
    this.gap = 2,
  });

  final Widget child;
  final Color background;
  final double ring;
  final double gap;

  @override
  Widget build(BuildContext context) => Container(
    padding: EdgeInsets.all(ring),
    decoration: const BoxDecoration(
      shape: BoxShape.circle,
      gradient: LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [ZBrand.amber, ZBrand.azure],
      ),
    ),
    child: Container(
      padding: EdgeInsets.all(gap),
      decoration: BoxDecoration(shape: BoxShape.circle, color: background),
      child: child,
    ),
  );
}

/// The round menu button used by the branded workspace headers.
class ZHeaderMenuButton extends StatelessWidget {
  const ZHeaderMenuButton({
    super.key,
    required this.dark,
    required this.onPressed,
  });

  final bool dark;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => IconButton(
    style: IconButton.styleFrom(
      backgroundColor: dark ? const Color(0xFF0D1B24) : Colors.white,
      side: BorderSide(
        color: ZBrand.azure.withValues(alpha: dark ? 0.34 : 0.26),
      ),
      minimumSize: const Size(42, 42),
      shape: const CircleBorder(),
    ),
    icon: const Icon(Icons.menu, size: 20),
    tooltip: 'Menu',
    onPressed: onPressed,
  );
}
