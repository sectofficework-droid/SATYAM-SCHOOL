-- REQ-FEAT-030 step 6 (2026-12-01): exam reminders, lead time configurable via
-- admin Settings (user: "exam reminder will be scheduled through admin web
-- setting"). Plan: governance/planning/REQ-FEAT-030-PUSH-NOTIFICATIONS-PLAN.md.

ALTER TABLE public.school_profile ADD COLUMN IF NOT EXISTS exam_reminder_lead_days integer NOT NULL DEFAULT 1;
ALTER TABLE public.exams ADD COLUMN IF NOT EXISTS reminder_sent_at timestamptz;

-- Daily cron target (scheduled below at 01:30 UTC = 07:00 IST): finds exams
-- exactly `exam_reminder_lead_days` days out that haven't been pushed yet,
-- resolves the affected class's currently-enrolled students, and dispatches
-- one push per exam via send-push. Same best-effort BEGIN/EXCEPTION posture
-- as the notice/alert triggers (SUPABASE_PUSH_INFRA.sql) - a push failure
-- must never be retried in a way that could double-fire, and must never
-- break the cron job's other exams in the same run. Live-verified
-- (2026-12-01): a throwaway exam row correctly resolved its class's real
-- enrolled students, dispatched via send-push (200 OK), set
-- reminder_sent_at, and a second run did NOT re-dispatch for that exam -
-- test row removed afterward, zero residue.
CREATE OR REPLACE FUNCTION public.send_exam_reminders() RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'vault', 'net'
AS $$
DECLARE
  v_lead_days integer;
  v_secret    text;
  v_exam      record;
  v_targets   jsonb;
BEGIN
  SELECT exam_reminder_lead_days INTO v_lead_days FROM school_profile LIMIT 1;
  v_lead_days := COALESCE(v_lead_days, 1);
  v_secret := public.get_app_secret('push_function_secret');

  FOR v_exam IN
    SELECT e.id, e.name, e.subject, e.class, e.date
    FROM exams e
    WHERE e.date = CURRENT_DATE + (v_lead_days || ' days')::interval
      AND e.reminder_sent_at IS NULL
  LOOP
    BEGIN
      SELECT COALESCE(jsonb_agg(jsonb_build_object('subject_type', 'student', 'subject_id', se.student_id::text)), '[]'::jsonb)
      INTO v_targets
      FROM student_enrollments se
      JOIN classes c ON c.id = se.class_id
      JOIN academic_years ay ON ay.id = se.academic_year_id AND ay.is_current = true
      WHERE c.name = v_exam.class;

      IF jsonb_array_length(v_targets) > 0 THEN
        PERFORM net.http_post(
          url     := 'https://hxkowdaugkkumvzyfsai.supabase.co/functions/v1/send-push',
          headers := jsonb_build_object('Content-Type', 'application/json', 'x-push-secret', v_secret),
          body    := jsonb_build_object(
            'targets', v_targets,
            'title',   v_exam.name || ' - ' || v_exam.subject,
            'body',    'Exam on ' || to_char(v_exam.date, 'DD Mon YYYY') || '. Good luck!',
            'data',    jsonb_build_object('type', 'exam_reminder', 'id', v_exam.id::text)
          )
        );
      END IF;

      UPDATE exams SET reminder_sent_at = now() WHERE id = v_exam.id;
    EXCEPTION WHEN OTHERS THEN
      NULL;
    END;
  END LOOP;
END;
$$;

SELECT cron.schedule('send-exam-reminders', '30 1 * * *', $$SELECT public.send_exam_reminders();$$);
