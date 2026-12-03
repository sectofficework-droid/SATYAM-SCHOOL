import 'package:flutter/material.dart';
import '../../core/theme/app_theme.dart';

// Shared friendly fallback UI for two situations a user can land in through
// no fault of their own: planned maintenance (MaintenanceService, checked at
// startup) and an unexpected widget-build crash (ErrorWidget.builder override
// in app_bootstrap.dart). Same look, different copy - neither should read as
// scary or broken, both say "we're working on it", not a dead end.
//
// Self-sufficient on purpose (own Directionality + Material): it can be
// inserted by ErrorWidget.builder at the exact point something failed,
// which isn't guaranteed to already sit under a MaterialApp/Directionality
// ancestor (e.g. if the app shell itself fails to build).
class FriendlyStatusScreen extends StatelessWidget {
  final String emoji;
  final String title;
  final String message;
  final VoidCallback? onRetry;
  const FriendlyStatusScreen({super.key, required this.emoji, required this.title, required this.message, this.onRetry});

  factory FriendlyStatusScreen.maintenance({required String message, VoidCallback? onRetry}) => FriendlyStatusScreen(
    emoji: '🛠️',
    title: "We'll Be Right Back",
    message: message,
    onRetry: onRetry,
  );

  factory FriendlyStatusScreen.error() => const FriendlyStatusScreen(
    emoji: '🌱',
    title: 'Something Went Wrong',
    message: "We're working on a better experience for you. Please try again in a moment.",
  );

  @override
  Widget build(BuildContext context) => Directionality(
    textDirection: TextDirection.ltr,
    child: Material(
      color: Colors.transparent,
      child: Container(
        decoration: const BoxDecoration(gradient: AppColors.navyGradient),
        child: SafeArea(
          child: Center(
            child: Padding(
              padding: const EdgeInsets.all(28),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Container(
                  width: 96, height: 96,
                  decoration: BoxDecoration(color: Colors.white.withValues(alpha: .12), shape: BoxShape.circle),
                  child: Center(child: Text(emoji, style: const TextStyle(fontSize: 44))),
                ),
                const SizedBox(height: 24),
                Text(title, textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 21, fontWeight: FontWeight.w800, color: Colors.white, fontFamily: 'Poppins')),
                const SizedBox(height: 10),
                Text(message, textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 14, color: Colors.white70, height: 1.5)),
                if (onRetry != null) ...[
                  const SizedBox(height: 28),
                  GestureDetector(
                    onTap: onRetry,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 14),
                      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(14)),
                      child: const Text('Try Again',
                        style: TextStyle(color: AppColors.navy, fontWeight: FontWeight.w700, fontFamily: 'Poppins')),
                    ),
                  ),
                ],
              ]),
            ),
          ),
        ),
      ),
    ),
  );
}
