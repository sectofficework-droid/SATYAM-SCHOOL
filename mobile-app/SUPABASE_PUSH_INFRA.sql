-- REQ-FEAT-030 (2026-11-30) - push notifications, rollout steps 2-3 (plan:
-- governance/planning/REQ-FEAT-030-PUSH-NOTIFICATIONS-PLAN.md).
--
-- Auth design for the send-push Edge Function: it has no Supabase Auth
-- session to verify (Postgres triggers can't present a user JWT, and this
-- project's mobile apps don't use Supabase Auth at all - see
-- SUPABASE_APP_AUTH.sql), so the function is deployed with verify_jwt=false
-- and instead checks a shared secret header against this value. The secret
-- is generated once here (never typed/pasted by a human, never seen by the
-- AI session that wrote this - supabase_vault.create_secret returns only
-- the new row's id, not the plaintext) and stored in supabase_vault, the
-- project's own encrypted secret store (already installed - see
-- `select * from vault.secrets` in session history). Both producers
-- (the triggers below) and the one consumer (the Edge Function, via the
-- RPC wrapper) read the same vault entry by name, so there is nothing to
-- keep in sync by hand.
select vault.create_secret(
  encode(gen_random_bytes(32), 'hex'),
  'push_function_secret',
  'REQ-FEAT-030: shared secret the send-push Edge Function uses to authorize callers that cannot present a Supabase JWT (DB triggers via pg_net). Rotate by re-running vault.update_secret with a new random value if ever needed.'
);

-- The Edge Function's own Supabase client talks over PostgREST (the public
-- `/rest/v1` API), which does not expose the `vault` schema directly - this
-- RPC wrapper is how it reads the secret above. service_role only; nothing
-- else may call it (the whole point is that this value must only ever
-- leave the database to the one trusted server-side caller).
CREATE OR REPLACE FUNCTION public.get_app_secret(p_name text) RETURNS text
LANGUAGE sql SECURITY DEFINER SET search_path TO 'public', 'vault'
AS $$
  SELECT decrypted_secret FROM vault.decrypted_secrets WHERE name = p_name;
$$;
REVOKE ALL ON FUNCTION public.get_app_secret(text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.get_app_secret(text) TO service_role;

-- Fires once per new Notice, pushes to the right audience. Mapping matches
-- the two real notice-feed queries already live in the apps -
-- teacher_notices_page.dart/teacher_home.dart pull
-- ['Everyone','All Staff','Management']; student_home.dart pulls
-- ['Everyone','All Students','Parents'] - so 'All Staff'/'Management' are
-- teacher-only pushes, 'All Students'/'Parents' are student-only, and
-- 'Everyone' reaches both. The entire body is one BEGIN/EXCEPTION block:
-- a push-dispatch failure (Edge Function down, FCM not configured yet,
-- network blip) must never block or roll back the notice itself from
-- saving - this is best-effort delivery bolted onto the real write, not
-- part of its correctness.
CREATE OR REPLACE FUNCTION public.notify_push_on_notice() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'vault', 'net'
AS $$
DECLARE
  v_secret   text;
  v_audience text;
BEGIN
  BEGIN
    v_secret := public.get_app_secret('push_function_secret');
    v_audience := CASE
      WHEN NEW.audience = 'Everyone' THEN 'everyone'
      WHEN NEW.audience IN ('All Staff', 'Management') THEN 'teachers'
      ELSE 'students'
    END;
    PERFORM net.http_post(
      url     := 'https://hxkowdaugkkumvzyfsai.supabase.co/functions/v1/send-push',
      headers := jsonb_build_object('Content-Type', 'application/json', 'x-push-secret', v_secret),
      body    := jsonb_build_object(
        'audience', v_audience,
        'title',    NEW.title,
        'body',     left(coalesce(NEW.content, ''), 200),
        'data',     jsonb_build_object('type', 'notice', 'id', NEW.id::text)
      )
    );
  EXCEPTION WHEN OTHERS THEN
    NULL;
  END;
  RETURN NEW;
END;
$$;
DROP TRIGGER IF EXISTS trg_notice_push ON public.notices;
CREATE TRIGGER trg_notice_push AFTER INSERT ON public.notices
  FOR EACH ROW EXECUTE FUNCTION public.notify_push_on_notice();

-- Fires once per new Student Alert, pushed only to that one student. Same
-- best-effort BEGIN/EXCEPTION posture as the notice trigger above.
CREATE OR REPLACE FUNCTION public.notify_push_on_student_alert() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'vault', 'net'
AS $$
DECLARE
  v_secret text;
BEGIN
  BEGIN
    v_secret := public.get_app_secret('push_function_secret');
    PERFORM net.http_post(
      url     := 'https://hxkowdaugkkumvzyfsai.supabase.co/functions/v1/send-push',
      headers := jsonb_build_object('Content-Type', 'application/json', 'x-push-secret', v_secret),
      body    := jsonb_build_object(
        'targets', jsonb_build_array(jsonb_build_object('subject_type', 'student', 'subject_id', NEW.student_id::text)),
        'title',   coalesce(NEW.title, 'Alert'),
        'body',    left(coalesce(NEW.message, ''), 200),
        'data',    jsonb_build_object('type', 'student_alert', 'id', NEW.id::text)
      )
    );
  EXCEPTION WHEN OTHERS THEN
    NULL;
  END;
  RETURN NEW;
END;
$$;
DROP TRIGGER IF EXISTS trg_student_alert_push ON public.student_alerts;
CREATE TRIGGER trg_student_alert_push AFTER INSERT ON public.student_alerts
  FOR EACH ROW EXECUTE FUNCTION public.notify_push_on_student_alert();
