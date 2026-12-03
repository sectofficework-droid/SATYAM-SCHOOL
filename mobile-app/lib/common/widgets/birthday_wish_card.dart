import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import '../../core/theme/app_theme.dart';
import 'party_paper_painters.dart';
import 's3_image.dart';

// The shareable wish image itself - rendered once off-screen, captured via
// RepaintBoundary, and shared as a PNG so WhatsApp (or anything else in the
// OS share sheet) gets a real image attachment, not just a text link.
// Styled like a printed party-invitation card (cream paper, speckled
// confetti print, a bunting banner strung across the top) rather than a
// flat app card, since it's meant to be read standalone outside the app.
class BirthdayWishCard extends StatelessWidget {
  final String name;
  final String? photoKey;
  final String? subtitle; // e.g. class-section label
  const BirthdayWishCard({super.key, required this.name, this.photoKey, this.subtitle});

  @override
  Widget build(BuildContext context) => Container(
    width: 320,
    clipBehavior: Clip.antiAlias,
    decoration: BoxDecoration(
      color: const Color(0xFFFFF8EC), // cream "paper"
      borderRadius: BorderRadius.circular(28),
      boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: .18), blurRadius: 18, offset: const Offset(0, 8))],
    ),
    child: Stack(children: [
      const Positioned.fill(child: CustomPaint(painter: ConfettiPaperPainter())),
      Padding(
        padding: const EdgeInsets.fromLTRB(24, 0, 24, 26),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const _BuntingBanner(),
          const SizedBox(height: 16),
          const Text('🎉 🎈 🎂 🎈 🎉', style: TextStyle(fontSize: 22)),
          const SizedBox(height: 16),
          Container(
            width: 124, height: 124,
            padding: const EdgeInsets.all(4),
            decoration: BoxDecoration(shape: BoxShape.circle, color: Colors.white,
              border: Border.all(color: AppColors.pink, width: 2)),
            child: ClipOval(child: S3Image(
              s3Key: photoKey,
              width: 112, height: 112, fit: BoxFit.cover,
              fallback: (_) => Container(
                color: AppColors.pinkLight,
                child: const Icon(Icons.person, color: AppColors.pink, size: 56),
              ),
            )),
          ),
          const SizedBox(height: 18),
          Text('HAPPY BIRTHDAY!',
            style: TextStyle(fontSize: 23, fontWeight: FontWeight.w800, color: AppColors.pink, letterSpacing: 1,
              shadows: [Shadow(color: Colors.white.withValues(alpha: .8), blurRadius: 1)])),
          const SizedBox(height: 8),
          Text(name, textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w700, color: AppColors.text)),
          if (subtitle != null && subtitle!.trim().isNotEmpty) ...[
            const SizedBox(height: 2),
            Text(subtitle!, style: const TextStyle(fontSize: 13, color: AppColors.textLight)),
          ],
          const SizedBox(height: 16),
          const Text(
            'Wishing you a wonderful day, from all of us at\nSatyam Stars International School!',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 12.5, color: AppColors.textLight, height: 1.5),
          ),
        ]),
      ),
    ]),
  );
}

// Flags strung along a thin line across the top edge, like party bunting.
class _BuntingBanner extends StatelessWidget {
  const _BuntingBanner();
  @override
  Widget build(BuildContext context) => SizedBox(
    height: 30,
    child: Stack(alignment: Alignment.topCenter, children: [
      Positioned(top: 6, left: 4, right: 4, child: Container(height: 1.5, color: AppColors.textLight.withValues(alpha: .4))),
      Row(
        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
        children: List.generate(9, (i) => ClipPath(
          clipper: _FlagClipper(),
          child: Container(width: 16, height: 22, color: partyPaperColors[i % partyPaperColors.length]),
        )),
      ),
    ]),
  );
}

class _FlagClipper extends CustomClipper<Path> {
  @override
  Path getClip(Size size) => Path()
    ..moveTo(0, 0)
    ..lineTo(size.width, 0)
    ..lineTo(size.width / 2, size.height)
    ..close();
  @override
  bool shouldReclip(CustomClipper<Path> oldClipper) => false;
}

// Preview dialog: shows the exact card that will be shared, with a Share
// button underneath. Capturing only happens on tap (not eagerly) so the
// student's photo - loaded over the network by S3Image - has already had
// time to load while the preview sits on screen.
Future<void> showBirthdayWishShareSheet(
  BuildContext context, {
  required String name,
  String? photoKey,
  String? subtitle,
}) {
  final boundaryKey = GlobalKey();
  bool sharing = false;

  return showDialog(
    context: context,
    barrierColor: Colors.black.withValues(alpha: .55),
    builder: (dialogCtx) => StatefulBuilder(
      builder: (dialogCtx, setState) => Dialog(
        backgroundColor: Colors.transparent,
        insetPadding: const EdgeInsets.symmetric(horizontal: 24),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          RepaintBoundary(
            key: boundaryKey,
            child: BirthdayWishCard(name: name, photoKey: photoKey, subtitle: subtitle),
          ),
          const SizedBox(height: 18),
          SizedBox(
            width: double.infinity,
            child: GestureDetector(
              onTap: sharing ? null : () async {
                setState(() => sharing = true);
                try {
                  final file = await _captureToTempFile(boundaryKey);
                  if (file != null) {
                    await Share.shareXFiles([XFile(file.path)],
                      text: 'Happy Birthday $name! 🎉');
                  }
                } finally {
                  if (dialogCtx.mounted) Navigator.of(dialogCtx).pop();
                }
              },
              child: Container(
                height: 48,
                decoration: BoxDecoration(gradient: AppColors.navyGradient, borderRadius: BorderRadius.circular(14)),
                child: Center(child: sharing
                  ? const SizedBox(width: 20, height: 20,
                      child: CircularProgressIndicator(strokeWidth: 2.4, color: Colors.white))
                  : const Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                      Icon(Icons.share_rounded, color: Colors.white, size: 18),
                      SizedBox(width: 8),
                      Text('Share Wish', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontFamily: 'Poppins')),
                    ])),
              ),
            ),
          ),
          const SizedBox(height: 10),
          GestureDetector(
            onTap: () => Navigator.of(dialogCtx).pop(),
            child: const Text('Cancel', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w600)),
          ),
        ]),
      ),
    ),
  );
}

Future<File?> _captureToTempFile(GlobalKey boundaryKey) async {
  final boundary = boundaryKey.currentContext?.findRenderObject() as RenderRepaintBoundary?;
  if (boundary == null) return null;
  final image = await boundary.toImage(pixelRatio: 3.0);
  final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
  if (byteData == null) return null;
  final bytes = byteData.buffer.asUint8List();
  final dir = await getTemporaryDirectory();
  final file = File('${dir.path}/birthday_wish_${DateTime.now().millisecondsSinceEpoch}.png');
  return file.writeAsBytes(bytes);
}
