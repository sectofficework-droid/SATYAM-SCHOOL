import 'dart:convert';
import 'package:http/http.dart' as http;

// REQ-BUG (2026-12-07, user: "teachers fails to load content" - live-traced
// via Supabase edge/postgres logs to a real device): every session-gated
// RPC (fetch_my_homework, fetch_attendance_for_class_date, fetch_my_syllabus,
// etc. - anything taking p_session_token, see verify_mobile_session in
// REQ-SEC-002's Category 3 migrations) rejects with a 400 + "Not authorized"
// once that token's mobile_sessions row expires (7-day sliding window - see
// mint_mobile_session/verify_mobile_session). AuthService.initSession() only
// checked that a session_token was *present* in the cached profile, never
// that it was still *valid* - so a teacher who hadn't opened the app in over
// a week stayed "logged in" locally while every single content screen
// (attendance, syllabus, exams, tasks, question bank, notebook, ...) failed
// independently with its own generic "failed to load" message and no path
// back to login.
//
// Wraps the http client Supabase.initialize() uses so this is caught once,
// globally, instead of adding expired-session detection to ~20 call sites.
// Only fires for an actual session RPC (p_session_token present in the
// request body) rejecting with exactly "Not authorized" - admin_*/kiosk_*
// RPCs raise the same message for unrelated (non-session) permission
// checks and don't take p_session_token, so they're never mistaken for an
// expired mobile session.
class SessionAwareHttpClient extends http.BaseClient {
  SessionAwareHttpClient(this._inner, this.onExpiredSession);

  final http.Client _inner;
  final void Function() onExpiredSession;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final response = await _inner.send(request);
    if (response.statusCode != 400 || request is! http.Request) return response;

    final bytes = await response.stream.toBytes();
    if (request.body.contains('"p_session_token"')) {
      final body = utf8.decode(bytes, allowMalformed: true);
      if (body.contains('"Not authorized"')) onExpiredSession();
    }
    return http.StreamedResponse(
      http.ByteStream.fromBytes(bytes),
      response.statusCode,
      contentLength: bytes.length,
      request: request,
      headers: response.headers,
      isRedirect: response.isRedirect,
      persistentConnection: response.persistentConnection,
      reasonPhrase: response.reasonPhrase,
    );
  }
}
