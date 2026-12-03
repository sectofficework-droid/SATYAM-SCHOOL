import 'package:supabase_flutter/supabase_flutter.dart';

// Single global on/off switch an admin flips directly in Supabase (see
// SUPABASE_MAINTENANCE_MODE.sql - no admin-panel toggle UI yet) before doing
// server-side work that would otherwise surface as confusing errors
// throughout the app. Checked once at startup (app_bootstrap.dart), not
// polled mid-session - an in-progress session isn't interrupted; the next
// app open (or tapping "Try Again" on the maintenance screen itself) picks
// up the new state.
class MaintenanceService {
  MaintenanceService._();
  static bool enabled = false;
  static String message = "We are adding a few features for you. We'll be right back shortly - thanks for your patience!";

  static Future<void> refresh() async {
    try {
      final res = await Supabase.instance.client
          .from('maintenance_mode')
          .select('enabled, message')
          .eq('id', 1)
          .maybeSingle();
      enabled = res?['enabled'] == true;
      final msg = res?['message'] as String?;
      if (msg != null && msg.trim().isNotEmpty) message = msg;
    } catch (_) {
      // No connectivity, or the migration hasn't been applied yet - leave
      // `enabled` exactly as it was (false by default on first boot, so this
      // fails open; unchanged on a later retry, so a flaky network recheck
      // can't wrongly let someone back in while maintenance is still on).
    }
  }
}
