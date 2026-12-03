import 'dart:math';
import 'package:flutter/material.dart';
import '../../core/theme/app_theme.dart';

// Shared palette for every "party paper" decoration (wish card confetti,
// bunting flags, top-banner balloons) so they all read as one family.
const partyPaperColors = [
  AppColors.pink, AppColors.amber, AppColors.green, AppColors.blue, AppColors.purple, AppColors.teal,
];

// Printed-looking speckle of confetti dots/dashes/diamonds. A fixed seed
// keeps the pattern identical on every rebuild (no visible jitter if the
// widget repaints) while still looking scattered.
class ConfettiPaperPainter extends CustomPainter {
  final double opacity;
  const ConfettiPaperPainter({this.opacity = .35});

  @override
  void paint(Canvas canvas, Size size) {
    final rnd = Random(7);
    for (var i = 0; i < 46; i++) {
      final paint = Paint()..color = partyPaperColors[i % partyPaperColors.length].withValues(alpha: opacity);
      final dx = rnd.nextDouble() * size.width;
      final dy = rnd.nextDouble() * size.height;
      switch (i % 3) {
        case 0:
          canvas.drawCircle(Offset(dx, dy), 2.6, paint);
          break;
        case 1:
          canvas.save();
          canvas.translate(dx, dy);
          canvas.rotate(rnd.nextDouble() * pi);
          canvas.drawRect(const Rect.fromLTWH(-4, -2, 8, 4), paint);
          canvas.restore();
          break;
        default:
          final path = Path()
            ..moveTo(dx, dy - 4)..lineTo(dx + 4, dy)..lineTo(dx, dy + 4)..lineTo(dx - 4, dy)..close();
          canvas.drawPath(path, paint);
      }
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

// A handful of light, translucent balloons (body + knot + curved string),
// fixed layout so it reads as print rather than randomly jittering.
class TransparentBalloonsPainter extends CustomPainter {
  const TransparentBalloonsPainter();

  static const _layout = [
    (dxFrac: .08, dyFrac: .30, r: 16.0, color: Colors.white),
    (dxFrac: .22, dyFrac: .70, r: 11.0, color: AppColors.pink),
    (dxFrac: .80, dyFrac: .28, r: 14.0, color: AppColors.amber),
    (dxFrac: .92, dyFrac: .68, r: 10.0, color: Colors.white),
    (dxFrac: .55, dyFrac: .18, r: 9.0,  color: AppColors.blue),
  ];

  @override
  void paint(Canvas canvas, Size size) {
    for (final b in _layout) {
      final center = Offset(b.dxFrac * size.width, b.dyFrac * size.height);
      final fill = Paint()..color = b.color.withValues(alpha: .22);
      final stroke = Paint()
        ..color = b.color.withValues(alpha: .35)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2;

      canvas.drawOval(Rect.fromCenter(center: center, width: b.r * 1.6, height: b.r * 2), fill);
      canvas.drawOval(Rect.fromCenter(center: center, width: b.r * 1.6, height: b.r * 2), stroke);

      final knotTip = Offset(center.dx, center.dy + b.r + 4);
      final knot = Path()
        ..moveTo(center.dx - 3, center.dy + b.r - 1)
        ..lineTo(center.dx + 3, center.dy + b.r - 1)
        ..lineTo(knotTip.dx, knotTip.dy)
        ..close();
      canvas.drawPath(knot, fill);

      final stringPaint = Paint()
        ..color = b.color.withValues(alpha: .3)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1;
      final stringPath = Path()..moveTo(knotTip.dx, knotTip.dy);
      stringPath.quadraticBezierTo(knotTip.dx - 4, knotTip.dy + 10, knotTip.dx + 2, knotTip.dy + 20);
      canvas.drawPath(stringPath, stringPaint);
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
