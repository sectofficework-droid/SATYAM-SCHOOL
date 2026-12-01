-- REQ-FEAT-030 (2026-11-30) - push notifications, step 1 of the rollout in
-- governance/planning/REQ-FEAT-030-PUSH-NOTIFICATIONS-PLAN.md. Ships with
-- zero triggers yet - this just lets a real device register/unregister its
-- FCM token so that can be verified live before anything sends to it.
--
-- One row per physical device-token. ON CONFLICT (fcm_token) DO UPDATE lets
-- the same physical device re-point to a new subject_type/subject_id if a
-- different person logs in on it later (e.g. a shared family tablet used by
-- two siblings, or a staff device re-issued to a different teacher) -
-- without that, a stale row would keep pushing the previous person's
-- notifications to a device they no longer use.
CREATE TABLE IF NOT EXISTS public.device_tokens (
  id           UUID DEFAULT gen_random_uuid() PRIMARY KEY,
  subject_type TEXT NOT NULL CHECK (subject_type IN ('teacher', 'student')),
  subject_id   UUID NOT NULL,
  fcm_token    TEXT NOT NULL UNIQUE,
  platform     TEXT NOT NULL DEFAULT 'android',
  created_at   TIMESTAMPTZ DEFAULT NOW(),
  updated_at   TIMESTAMPTZ DEFAULT NOW()
);
CREATE INDEX IF NOT EXISTS idx_device_tokens_subject ON public.device_tokens (subject_type, subject_id);

-- Same posture as every other mobile-facing table since REQ-SEC-002: mobile
-- (anon role) never gets a direct table grant, only through the two
-- SECURITY DEFINER RPCs below. Admin panel gets no policy at all here -
-- nothing in the admin panel needs to read this table directly; the
-- send-push Edge Function reads it via the service_role key, which bypasses
-- RLS entirely.
ALTER TABLE public.device_tokens ENABLE ROW LEVEL SECURITY;
-- This project's schema auto-grants anon a default table privilege on new
-- tables (the gotcha first hit on student_daily_log, REQ-FEAT-017) - revoke
-- it explicitly up front this time rather than discovering it later.
REVOKE ALL ON public.device_tokens FROM anon;
REVOKE ALL ON public.device_tokens FROM authenticated;

-- Called right after login/session-restore and on every FCM token refresh.
CREATE OR REPLACE FUNCTION public.register_device_token(
  p_subject_type text, p_subject_id uuid, p_session_token text, p_fcm_token text
) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'extensions'
AS $$
BEGIN
  IF NOT public.verify_mobile_session(p_subject_type, p_subject_id, p_session_token) THEN
    RAISE EXCEPTION 'Not authorized';
  END IF;
  INSERT INTO public.device_tokens (subject_type, subject_id, fcm_token)
  VALUES (p_subject_type, p_subject_id, p_fcm_token)
  ON CONFLICT (fcm_token) DO UPDATE
    SET subject_type = EXCLUDED.subject_type,
        subject_id   = EXCLUDED.subject_id,
        updated_at   = now();
END;
$$;
REVOKE ALL ON FUNCTION public.register_device_token(text, uuid, text, text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.register_device_token(text, uuid, text, text) TO anon;

-- Called from AuthService.signOut(), same "possession of the token is
-- proof enough" posture as the pre-existing revoke_mobile_session(p_token) -
-- no separate identity check, since by the time sign-out runs the mobile
-- session itself may already be revoked (signOut calls this before
-- revoke_mobile_session precisely so this isn't gated on a session that's
-- about to disappear).
CREATE OR REPLACE FUNCTION public.unregister_device_token(p_fcm_token text) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'extensions'
AS $$
BEGIN
  DELETE FROM public.device_tokens WHERE fcm_token = p_fcm_token;
END;
$$;
REVOKE ALL ON FUNCTION public.unregister_device_token(text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.unregister_device_token(text) TO anon;
