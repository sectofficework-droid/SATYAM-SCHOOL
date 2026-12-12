import 'dart:async';
import 'dart:convert';
import 'package:flutter/widgets.dart';
import 'package:get/get.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'supabase_service.dart';
import 'push_notification_service.dart';
import '../app_config.dart';

// kiosk: the standalone Attendance flavor - never persists a session (see
// runSatyamApp/AppConfig), so AuthService's login/session methods below are
// only ever used by the teacher/student flavors.
enum UserRole { teacher, student, kiosk, none }

class AuthService extends GetxService {
  static AuthService get to => Get.find();

  final _storage = const FlutterSecureStorage();

  final role       = UserRole.none.obs;
  final profile    = Rx<Map<String, dynamic>?>(null);
  final isLoggedIn = false.obs;
  bool _handlingExpiredSession = false;

  // REQ-SEC-002 Category 3 (2026-09-19): the session token minted by
  // teacher_login/student_login/redeem_impersonation_code/
  // get_sibling_profile (all of which flow through _saveSession below) -
  // required by every session-gated RPC from here on. Cached as part of
  // the same profile blob, so it survives an app restart the same way the
  // rest of the profile already does.
  String? get sessionToken => profile.value?['session_token'] as String?;

  // Sibling profile switcher (Student app only) - real enrolled students an
  // admin has linked to the current one via student_siblings.sibling_student_id
  // (see SUPABASE_SIBLING_SWITCHER.sql). Cached summaries for the Home
  // dashboard's switcher row: [{id, first_name, last_name, photo_url,
  // class_name, section_name}].
  final linkedSiblings = <Map<String, dynamic>>[].obs;

  Future<void> initSession() async {
    String? roleStr;
    String? profileJson;
    try {
      roleStr     = await _storage.read(key: 'user_role');
      profileJson = await _storage.read(key: 'user_profile');
    } catch (_) {
      // flutter_secure_storage's Android backend (EncryptedSharedPreferences/
      // Keystore) is known to throw on some devices/Android versions,
      // including on a device's very first read - and this runs before
      // runApp() (see app_bootstrap.dart), inside the same runZonedGuarded
      // that has no recovery path but to log and stop. An uncaught throw
      // here meant runApp() never got called at all - the native launch
      // background stays on screen forever with no crash dialog, which is
      // indistinguishable from "stuck on splash" to anyone hitting it,
      // including every brand-new Play Store tester on an affected device.
      // Treat it exactly like "no stored session" (same as the null check
      // below) so the user reaches the normal login screen instead of a
      // silent dead end. Best-effort clear in case the underlying keyset
      // is actually corrupt, not just this one read - otherwise the same
      // device would hit this every single launch with no way out.
      try {
        await _storage.delete(key: 'user_role');
        await _storage.delete(key: 'user_profile');
      } catch (_) {}
      return;
    }
    if (roleStr == null || profileJson == null) return;

    // Each build is locked to one role (see AppConfig) - but on Windows
    // desktop specifically, the teacher and student builds share the same
    // flutter_secure_storage (same exe identity; unlike Android, which gets
    // separate encrypted storage per flavor's applicationId for free), so
    // logging into one flavor on a dev machine and then launching the other
    // could otherwise silently restore the WRONG role's cached session -
    // e.g. a teacher-locked build showing a student's profile data inside
    // its own teacher-shaped Home screen. Never restore a session whose
    // role doesn't match this build's locked role; just drop the stale
    // cache instead, same as if nobody had ever logged in on this build.
    final expectedRole = AppConfig.lockedRole == UserRole.teacher ? 'teacher' : 'student';
    if (AppConfig.lockedRole != UserRole.kiosk && roleStr != expectedRole) {
      await _storage.delete(key: 'user_role');
      await _storage.delete(key: 'user_profile');
      return;
    }

    try {
      final p = jsonDecode(profileJson) as Map<String, dynamic>;

      // REQ-BUG-015 (2026-10-04): a session cached before Cat3 Group A
      // shipped (2026-09-19) has no 'session_token' field at all - restoring
      // it as fully logged-in left every session-gated RPC (leave requests,
      // queries, alerts, tasks, daily tasks, edit requests, documents, and
      // now attendance history) silently failing with no error shown, since
      // each call site only guards on `sessionToken != null` rather than
      // detecting the gap up front. Fixing at the root instead of patching
      // every call site: don't restore a tokenless session as logged-in at
      // all - drop the stale cache (same as the role-mismatch branch above)
      // so the user lands on the normal login screen and gets a fresh,
      // token-bearing session on their next successful login.
      if (p['session_token'] == null) {
        await _storage.delete(key: 'user_role');
        await _storage.delete(key: 'user_profile');
        return;
      }

      profile.value    = p;
      role.value       = roleStr == 'teacher' ? UserRole.teacher : UserRole.student;
      isLoggedIn.value = true;
      if (role.value == UserRole.student) await refreshLinkedSiblings();
    } catch (_) {}
  }

  Future<String?> loginTeacher(String empId, String password) async {
    try {
      final result = await SupabaseService.client.rpc(
        'teacher_login',
        params: {'p_employee_id': empId.trim(), 'p_password': password},
      );
      if (result == null) return 'Incorrect Employee ID or password.';
      final p = (result is Map) ? Map<String, dynamic>.from(result) : jsonDecode(result as String) as Map<String, dynamic>;
      await _saveSession('teacher', p);
      return null;
    } catch (e) {
      return _friendlyError(e.toString());
    }
  }

  Future<String?> loginStudent(String enrollNo, String password) async {
    try {
      final result = await SupabaseService.client.rpc(
        'student_login',
        params: {'p_enrollment_no': enrollNo.trim(), 'p_password': password},
      );
      if (result == null) return 'Incorrect Enrollment No. or password.';
      final p = (result is Map) ? Map<String, dynamic>.from(result) : jsonDecode(result as String) as Map<String, dynamic>;
      await _saveSession('student', p);
      await refreshLinkedSiblings();
      return null;
    } catch (e) {
      return _friendlyError(e.toString());
    }
  }

  // Re-fetches which real, admin-linked siblings the CURRENTLY active
  // student has - called after login, session restore, and after switching
  // (so the strip reflects the newly-active student's own siblings, not the
  // one just switched away from).
  Future<void> refreshLinkedSiblings() async {
    final studentId = profile.value?['id'] as String?;
    if (studentId == null) { linkedSiblings.clear(); return; }
    try {
      final result = await SupabaseService.client.rpc(
        'get_linked_siblings',
        params: {'p_student_id': studentId},
      );
      final list = (result is List) ? result : (jsonDecode(result as String? ?? '[]') as List);
      linkedSiblings.value = list.map((e) => Map<String, dynamic>.from(e as Map)).toList();
    } catch (_) {
      linkedSiblings.clear();
    }
  }

  // Switches the active session to a linked sibling's own full profile, no
  // password - get_sibling_profile only returns data when student_siblings
  // genuinely links the two ids (set by an admin), so this can't be used to
  // reach an arbitrary student. Reuses the same _saveSession path login
  // already uses, so the switched-to sibling becomes a normal fully-active
  // session, not a special "viewing" mode.
  Future<String?> switchToSibling(String targetStudentId) async {
    final currentId = profile.value?['id'] as String?;
    if (currentId == null) return 'No active session.';
    try {
      final result = await SupabaseService.client.rpc(
        'get_sibling_profile',
        params: {'p_current_student_id': currentId, 'p_target_student_id': targetStudentId},
      );
      if (result == null) return 'Could not switch profile - this student is no longer linked as a sibling.';
      final p = (result is Map) ? Map<String, dynamic>.from(result) : jsonDecode(result as String) as Map<String, dynamic>;
      await _saveSession('student', p);
      await refreshLinkedSiblings();
      return null;
    } catch (e) {
      return _friendlyError(e.toString());
    }
  }

  // Redeems a one-time admin-generated access code (see
  // mobile-app/SUPABASE_IMPERSONATION.sql) and logs straight into that
  // student's/teacher's account - no password needed. `role` is always
  // AppConfig.lockedRole (this build's own fixed role, never user-typed),
  // so a code generated for a student can't be redeemed inside the teacher
  // app build or vice versa. Reuses _saveSession, so the resulting session
  // is indistinguishable from a normal login.
  Future<String?> loginWithAccessCode(String code, UserRole role) async {
    try {
      final result = await SupabaseService.client.rpc(
        'redeem_impersonation_code',
        params: {
          'p_code': code.trim(),
          'p_expected_role': role == UserRole.teacher ? 'teacher' : 'student',
        },
      );
      if (result == null) return 'Invalid or expired code.';
      final p = (result is Map) ? Map<String, dynamic>.from(result) : jsonDecode(result as String) as Map<String, dynamic>;
      await _saveSession(role == UserRole.teacher ? 'teacher' : 'student', p);
      return null;
    } on PostgrestException catch (e) {
      // The RPC's RAISE EXCEPTION text is already a human-readable message
      // ("This code has expired.", "This code has already been used.", etc.)
      return e.message;
    } catch (e) {
      return _friendlyError(e.toString());
    }
  }

  Future<void> _saveSession(String roleStr, Map<String, dynamic> p) async {
    await _storage.write(key: 'user_role',    value: roleStr);
    await _storage.write(key: 'user_profile', value: jsonEncode(p));
    profile.value    = p;
    role.value       = roleStr == 'teacher' ? UserRole.teacher : UserRole.student;
    isLoggedIn.value = true;

    // REQ-FEAT-030: every real login/impersonation/sibling-switch flows
    // through here, so this is the one place that needs to register the
    // device's push token for whoever is now active - not awaited, same
    // "don't let a non-critical network call delay the UI" posture as the
    // rest of this file.
    final subjectId = p['id'] as String?;
    final token = p['session_token'] as String?;
    if (subjectId != null && token != null) {
      unawaited(PushNotificationService.instance.registerForCurrentSession(
        subjectType: roleStr, subjectId: subjectId, sessionToken: token,
      ));
    }
  }

  // Merges fields (e.g. after a profile edit) into the cached session
  // without a full re-login, and re-persists so it survives an app restart.
  Future<void> updateProfileFields(Map<String, dynamic> patch) async {
    if (profile.value == null) return;
    final updated = {...profile.value!, ...patch};
    await _storage.write(key: 'user_profile', value: jsonEncode(updated));
    profile.value = updated;
  }

  // Called by SessionAwareHttpClient when ANY session-gated RPC rejects
  // with "Not authorized" - i.e. the cached session_token no longer has a
  // matching live row in mobile_sessions (commonly: the 7-day sliding
  // window simply lapsed from not opening the app - see
  // session_aware_http_client.dart for the full trace). A burst of calls
  // can all fail near-simultaneously on app start (teacher_home's own
  // _loadNotifications alone fires ~6), so this only runs once per actual
  // expiry rather than once per failed call.
  Future<void> handleExpiredSession() async {
    if (!isLoggedIn.value || _handlingExpiredSession) return;
    _handlingExpiredSession = true;
    try {
      await signOut();
      Get.snackbar(
        'Session Expired',
        'Please log in again to continue.',
        snackPosition: SnackPosition.BOTTOM,
      );
    } finally {
      _handlingExpiredSession = false;
    }
  }

  Future<void> signOut() async {
    // Best-effort, and deliberately before the session itself is revoked
    // below - unregisterCurrentDevice() only needs possession of the FCM
    // token (see SUPABASE_DEVICE_TOKENS.sql), so ordering doesn't strictly
    // matter here, but stopping pushes for this identity as early as
    // possible in the sign-out sequence is the safer default.
    await PushNotificationService.instance.unregisterCurrentDevice();

    // Best-effort server-side revocation - a network failure here shouldn't
    // block the local sign-out (the token still expires on its own within
    // 7 days either way).
    final token = sessionToken;
    if (token != null) {
      try {
        await SupabaseService.client.rpc('revoke_mobile_session', params: {'p_token': token});
      } catch (_) {}
    }
    await _storage.delete(key: 'user_role');
    await _storage.delete(key: 'user_profile');
    profile.value    = null;
    role.value       = UserRole.none;
    isLoggedIn.value = false;
    linkedSiblings.clear();

    // Every call site reaches this via a confirmation dialog's "Sign Out"
    // button: Get.back() (closing the dialog) and this offAllNamed (wiping
    // the entire stack down to a fresh /login) land back-to-back with no
    // real navigation in between, so the dialog's own pop transition (and
    // the tapped button's splash) is still mid-teardown on the very next
    // frame when offAllNamed rips out that same element tree - observed
    // live as "Assertion failed: _dependents.isEmpty is not true" followed
    // by "Tried to build dirty widget in the wrong build scope" on
    // _InkResponseStateWidget, which in a debug/profile build can bring
    // down the whole engine ("Application finished.") right after sign-out.
    // Deferring to the next frame lets that pop transition finish settling
    // first, so offAllNamed only ever tears down an already-quiescent tree.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      Get.offAllNamed('/login');
    });
  }

  String _friendlyError(String raw) {
    // REQ-SEC-023: teacher_login/student_login now rate-limit (5 fails ->
    // 15-min lockout), same 'locked_out:N' RAISE EXCEPTION format and
    // regex this project's kiosk PIN dialog already parses.
    final lockedMatch = RegExp(r'locked_out:(\d+)').firstMatch(raw);
    if (lockedMatch != null) {
      return 'Too many incorrect attempts. Try again in ${lockedMatch.group(1)} minute(s).';
    }
    if (raw.contains('network') || raw.contains('SocketException')) return 'No internet connection.';
    return 'Something went wrong. Please try again.';
  }
}
