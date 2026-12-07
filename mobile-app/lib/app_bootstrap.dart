import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:http/http.dart' as http;
import 'package:firebase_core/firebase_core.dart';
import 'core/theme/app_theme.dart';
import 'core/services/auth_service.dart';
import 'core/services/push_notification_service.dart';
import 'core/services/maintenance_service.dart';
import 'core/services/session_aware_http_client.dart';
import 'core/app_config.dart';
import 'core/utils/diagnostic_logger.dart';
import 'common/widgets/friendly_status_screen.dart';
import 'app/routes/app_routes.dart';

const _supabaseUrl = 'https://hxkowdaugkkumvzyfsai.supabase.co';
const _supabaseKey = 'eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6Imh4a293ZGF1Z2trdW12enlmc2FpIiwicm9sZSI6ImFub24iLCJpYXQiOjE3ODE2NDY0MDksImV4cCI6MjA5NzIyMjQwOX0.uD3gr1gggx6h0wfgT4ee-QOK0krb4TT08_iXorN4wU0';

const adminPanelUrl = 'https://satyam-stars-international-school-admin-61n7y0ovt.vercel.app';

// Shared startup for both the Teacher and Student flavor builds - each entry
// point (main_teacher.dart / main_student.dart) sets the locked role and
// passes in its own role-only GetPage list before calling this, so the two
// apps share every bit of init/session/theme logic without duplicating it.
Future<void> runSatyamApp({
  required UserRole role,
  required List<GetPage> pages,
}) async {
  // Global error capture (AGENTS.md §L7) - runZonedGuarded catches async
  // errors outside Flutter's own error zone; FlutterError.onError and
  // PlatformDispatcher.onError catch framework/platform errors that would
  // otherwise only print to the console and be lost once the app restarts.
  await runZonedGuarded(() async {
    WidgetsFlutterBinding.ensureInitialized();
    AppConfig.lockedRole = role;

    // REQ-BUG (2026-12-01, live-confirmed via adb logcat on a real new-install
    // device): every step here used to be a bare `await` with no bound on how
    // long it could take. On at least one real device a platform-channel call
    // in this sequence never returned (no exception, no log - this is a
    // release build, so kDebugMode-gated prints never fire either) and
    // runApp() below was never reached. Android's own ViewRootImpl kept
    // retrying its pre-draw ("wait for Flutter's first frame") check forever -
    // confirmed live via `dumpsys gfxinfo`: "Total frames rendered: 0" after
    // the app had been running and consuming CPU for over a minute. From the
    // outside that is indistinguishable from "stuck on splash screen" - no
    // crash dialog, nothing to screenshot or report. Every step that isn't
    // essential to the Supabase client itself existing now has a bounded
    // timeout + swallowed failure, same "degrade, don't hang" posture as
    // AuthService.initSession()'s own try/catch - so a single slow/stuck
    // platform call can delay startup but can never block it forever.
    try {
      await DiagnosticLogger.instance.init().timeout(const Duration(seconds: 3));
    } catch (_) {}

    FlutterError.onError = (FlutterErrorDetails details) {
      DiagnosticLogger.instance.error(
        details.exceptionAsString(),
        {'stack': details.stack?.toString(), 'library': details.library},
      );
      FlutterError.presentError(details);
    };
    PlatformDispatcher.instance.onError = (Object error, StackTrace stack) {
      DiagnosticLogger.instance.fatal(error.toString(), {'stack': stack.toString()});
      return true;
    };
    // Replaces Flutter's default error box (the debug-mode red screen, or an
    // unhelpfully blank grey box in release) with a friendly "we're working
    // on it" message wherever a widget fails to build - FlutterError.onError
    // above already logs the real error, this only changes what the user sees.
    ErrorWidget.builder = (details) => FriendlyStatusScreen.error();

    SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
    SystemChrome.setSystemUIOverlayStyle(const SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarIconBrightness: Brightness.light,
    ));

    try {
      await Supabase.initialize(
        url: _supabaseUrl,
        publishableKey: _supabaseKey,
        httpClient: SessionAwareHttpClient(http.Client(), () {
          if (Get.isRegistered<AuthService>()) AuthService.to.handleExpiredSession();
        }),
      ).timeout(const Duration(seconds: 10));
    } catch (error, stack) {
      // Supabase not initializing is a real problem (every screen needs its
      // client) - but reaching runApp() so the user sees *something* (and so
      // this gets logged/reported instead of a silent forever-hang) is still
      // strictly better than never drawing a frame at all.
      DiagnosticLogger.instance.fatal('Supabase.initialize failed or timed out: $error', {'stack': stack.toString()});
    }
    unawaited(DiagnosticLogger.instance.refreshEnabledFlag());
    // Awaited (unlike the diagnostics flag above) so the very first frame
    // already reflects it - otherwise splash/login would flash briefly
    // before flipping to the maintenance screen a moment later.
    try {
      await MaintenanceService.refresh().timeout(const Duration(seconds: 5));
    } catch (_) {}

    // Register and initialise AuthService (restores session from secure storage)
    final authService = Get.put(AuthService());
    try {
      await authService.initSession().timeout(const Duration(seconds: 5));
    } catch (_) {}

    // REQ-FEAT-030: push notifications - skipped entirely for the kiosk
    // flavor. Firebase.initializeApp() itself is pure native-SDK setup (no
    // UI involved) so it's safe to await here with a bound, same posture as
    // everything else above.
    if (role != UserRole.kiosk) {
      try {
        await Firebase.initializeApp().timeout(const Duration(seconds: 8));
      } catch (error, stack) {
        DiagnosticLogger.instance.error('Firebase.initializeApp failed or timed out: $error', {'stack': stack.toString()});
      }
    }

    runApp(SatyamSchoolApp(pages: pages));

    // PushNotificationService.init() calls FirebaseMessaging.requestPermission(),
    // which shows a system dialog attached to the app's own window - calling
    // it before runApp() creates a real deadlock (confirmed live via adb:
    // "Total frames rendered: 0" + an unbounded native predraw retry loop,
    // the exact same class of symptom as the REQ-BUG above, caused this
    // time by requesting a permission before there was any window to attach
    // its dialog to). Fire-and-forget after runApp() instead, so it runs
    // once the window actually exists and can never block startup again.
    if (role != UserRole.kiosk) {
      unawaited(() async {
        try {
          await PushNotificationService.instance.init();
          final profile = authService.profile.value;
          final sessionToken = authService.sessionToken;
          final subjectId = profile?['id'] as String?;
          if (subjectId != null && sessionToken != null) {
            await PushNotificationService.instance.registerForCurrentSession(
              subjectType: role == UserRole.teacher ? 'teacher' : 'student',
              subjectId: subjectId, sessionToken: sessionToken,
            );
          }
        } catch (error, stack) {
          DiagnosticLogger.instance.error('Push notification init failed: $error', {'stack': stack.toString()});
        }
      }());
    }
  }, (Object error, StackTrace stack) {
    DiagnosticLogger.instance.fatal(error.toString(), {'stack': stack.toString(), 'source': 'runZonedGuarded'});
  });
}

class SatyamSchoolApp extends StatefulWidget {
  final List<GetPage> pages;
  const SatyamSchoolApp({super.key, required this.pages});

  @override
  State<SatyamSchoolApp> createState() => _SatyamSchoolAppState();
}

// Replays the splash intro whenever the app comes back to the foreground
// after having been away for a while - e.g. closed today and reopened
// tomorrow without logging out. On Android/iOS the OS often keeps the
// Flutter engine alive when an app is "closed" (swiped from recents), so
// main() never reruns and the app would otherwise just resume straight to
// whatever screen was last open, skipping the intro entirely. A short
// threshold avoids replaying it for brief interruptions like the camera/
// gallery picker used by photo uploads.
class _SatyamSchoolAppState extends State<SatyamSchoolApp> with WidgetsBindingObserver {
  static const _replayThreshold = Duration(minutes: 5);
  DateTime? _pausedAt;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) {
      _pausedAt = DateTime.now();
      return;
    }
    if (state != AppLifecycleState.resumed || _pausedAt == null) return;

    final awayFor = DateTime.now().difference(_pausedAt!);
    _pausedAt = null;
    if (awayFor < _replayThreshold) return;

    final current = Get.currentRoute;
    if (current != Routes.splash && current != Routes.login) {
      Get.offAllNamed(Routes.splash);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (MaintenanceService.enabled) {
      return GetMaterialApp(
        title: 'Satyam School',
        theme: AppTheme.light,
        debugShowCheckedModeBanner: false,
        home: FriendlyStatusScreen.maintenance(
          message: MaintenanceService.message,
          onRetry: () async {
            await MaintenanceService.refresh();
            if (mounted) setState(() {});
          },
        ),
      );
    }
    return GetMaterialApp(
      title: 'Satyam School',
      theme: AppTheme.light,
      debugShowCheckedModeBanner: false,
      defaultTransition: Transition.cupertino,
      transitionDuration: const Duration(milliseconds: 280),
      initialRoute: Routes.splash,
      getPages: widget.pages,
    );
  }
}
