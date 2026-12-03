import 'package:flutter/material.dart';
import '../../core/theme/app_theme.dart';
import 'party_paper_painters.dart';

const double birthdayTopBannerHeight = 44;

// All-day strip pinned above the regular app bar on the birthday person's
// own account - unlike birthday_celebration_overlay.dart's full-screen
// dialog (shown once, first app-open of the day, then dismissed for good),
// this stays available every time they reopen the app that day. Closing it
// only hides it for the current app session (not persisted), so it comes
// back next launch while it's still their birthday.
class BirthdayTopBanner extends StatelessWidget {
  final String name;
  final VoidCallback onClose;
  const BirthdayTopBanner({super.key, required this.name, required this.onClose});

  @override
  Widget build(BuildContext context) => Container(
    height: birthdayTopBannerHeight,
    clipBehavior: Clip.antiAlias,
    decoration: const BoxDecoration(
      gradient: LinearGradient(colors: [Color(0xFFFFE9D6), Color(0xFFFFE1EC)],
        begin: Alignment.centerLeft, end: Alignment.centerRight),
    ),
    child: Stack(children: [
      const Positioned.fill(child: CustomPaint(painter: TransparentBalloonsPainter())),
      SafeArea(
        bottom: false,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14),
          child: Row(children: [
            Expanded(
              child: Text('🎉 Happy Birthday, $name! 🎉',
                textAlign: TextAlign.center,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: AppColors.navy)),
            ),
            GestureDetector(
              onTap: onClose,
              child: Icon(Icons.close_rounded, size: 16, color: AppColors.navy.withValues(alpha: .5)),
            ),
          ]),
        ),
      ),
    ]),
  );
}
