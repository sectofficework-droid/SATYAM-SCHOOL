import 'dart:io';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:get/get.dart';
import '../app_config.dart';
import '../../app/routes/app_routes.dart';
import 'supabase_service.dart';
import 'auth_service.dart' show UserRole;

// REQ-FEAT-030. Android-only (see pubspec.yaml/plan doc - no iOS target
// exists for this app). Never initialized for the Attendance kiosk flavor
// (shared device, no personal login/session - see every call site's
// AppConfig.lockedRole guard) - only Teacher and Student builds use this.
//
// Must stay a TOP-LEVEL (or static) function - the background isolate FCM
// spins up to run this has no access to anything built after
// runApp()/Get.put(), so this can only do work that doesn't depend on the
// rest of the app's state.
@pragma('vm:entry-point')
Future<void> firebaseMessagingBackgroundHandler(RemoteMessage message) async {}

class PushNotificationService {
  PushNotificationService._();
  static final PushNotificationService instance = PushNotificationService._();

  static const _channelId = 'default_channel';
  final _localNotifications = FlutterLocalNotificationsPlugin();
  bool _initialized = false;

  // Called once from app_bootstrap.dart, after Supabase.initialize() and
  // after AuthService's session restore - registering a token needs a
  // logged-in session's id, so there's nothing useful to do before then for
  // a cold start (a fresh login path calls registerForCurrentSession()
  // itself instead, see auth_service.dart).
  Future<void> init() async {
    if (AppConfig.lockedRole == UserRole.kiosk || _initialized) return;
    _initialized = true;

    FirebaseMessaging.onBackgroundMessage(firebaseMessagingBackgroundHandler);

    await _localNotifications.initialize(
      const InitializationSettings(android: AndroidInitializationSettings('@mipmap/ic_launcher')),
      onDidReceiveNotificationResponse: (response) {
        final type = response.payload;
        if (type != null) _navigateForType(type);
      },
    );
    if (Platform.isAndroid) {
      await _localNotifications
          .resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>()
          ?.createNotificationChannel(const AndroidNotificationChannel(
            _channelId, 'General',
            description: 'Notices, alerts, exam and fee reminders',
            importance: Importance.high,
          ));
    }

    await FirebaseMessaging.instance.requestPermission();

    // Foreground messages don't auto-display on Android - FCM only does that
    // when the app is backgrounded/terminated. Show it ourselves so the
    // behavior (banner + sound) is the same regardless of app state.
    FirebaseMessaging.onMessage.listen((message) {
      final n = message.notification;
      if (n == null) return;
      _localNotifications.show(
        message.hashCode,
        n.title, n.body,
        const NotificationDetails(android: AndroidNotificationDetails(
          _channelId, 'General', importance: Importance.high, priority: Priority.high,
        )),
        payload: message.data['type'] as String?,
      );
    });

    FirebaseMessaging.onMessageOpenedApp.listen((message) {
      final type = message.data['type'] as String?;
      if (type != null) _navigateForType(type);
    });
    final initial = await FirebaseMessaging.instance.getInitialMessage();
    final initialType = initial?.data['type'] as String?;
    if (initialType != null) _navigateForType(initialType);

    FirebaseMessaging.instance.onTokenRefresh.listen((_) => _reRegisterWithLastSession());
  }

  // Called after every successful login/session-restore (app_bootstrap.dart,
  // auth_service.dart's _saveSession) and on token refresh above -
  // re-registering is always safe (the RPC upserts on fcm_token, see
  // SUPABASE_DEVICE_TOKENS.sql). Takes the session's identity as parameters
  // rather than reading AuthService directly, so this file has no dependency
  // on auth_service.dart (which itself needs to call this - a direct import
  // either way would be circular).
  String? _lastSubjectType, _lastSubjectId, _lastSessionToken;

  Future<void> registerForCurrentSession({
    required String subjectType, required String subjectId, required String sessionToken,
  }) async {
    if (AppConfig.lockedRole == UserRole.kiosk) return;
    _lastSubjectType = subjectType; _lastSubjectId = subjectId; _lastSessionToken = sessionToken;
    try {
      final fcmToken = await FirebaseMessaging.instance.getToken();
      if (fcmToken == null) return;
      await SupabaseService.registerDeviceToken(
        subjectType: subjectType, subjectId: subjectId, sessionToken: sessionToken, fcmToken: fcmToken,
      );
    } catch (_) {
      // Best-effort - a failed registration just means this device won't get
      // pushes until the next login/app-open retries it, same "degrade, not
      // crash" posture as every other non-critical startup step.
    }
  }

  Future<void> _reRegisterWithLastSession() async {
    final type = _lastSubjectType, id = _lastSubjectId, token = _lastSessionToken;
    if (type == null || id == null || token == null) return;
    await registerForCurrentSession(subjectType: type, subjectId: id, sessionToken: token);
  }

  // Called from AuthService.signOut() before the session itself is torn
  // down, so this device stops receiving this identity's pushes immediately.
  Future<void> unregisterCurrentDevice() async {
    if (AppConfig.lockedRole == UserRole.kiosk) return;
    try {
      final fcmToken = await FirebaseMessaging.instance.getToken();
      if (fcmToken != null) await SupabaseService.unregisterDeviceToken(fcmToken);
    } catch (_) {}
  }

  void _navigateForType(String type) {
    final isTeacher = AppConfig.lockedRole == UserRole.teacher;
    switch (type) {
      case 'notice':
        Get.toNamed(isTeacher ? Routes.teacherNotices : Routes.studentNotices);
        break;
      case 'fee_reminder':
        if (!isTeacher) Get.toNamed(Routes.studentFees);
        break;
      case 'student_alert':
      case 'exam_reminder':
        Get.toNamed(isTeacher ? Routes.teacherHome : Routes.studentHome);
        break;
    }
  }
}
