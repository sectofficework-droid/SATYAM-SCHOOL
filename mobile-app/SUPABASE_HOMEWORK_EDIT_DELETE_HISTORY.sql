-- ─────────────────────────────────────────────────────────────────────────────
-- Homework: edit + delete (own-record, same shape as syllabus's
-- update_syllabus_chapter_name/delete_syllabus_chapter) plus a full activity
-- history - every create/update/delete is logged with who did it and when,
-- so a deleted homework's history survives even after the row itself is gone
-- (homework_id is NOT a foreign key here on purpose).
-- Run this in Supabase Dashboard → SQL Editor
-- ─────────────────────────────────────────────────────────────────────────────

ALTER TABLE public.homework ADD COLUMN IF NOT EXISTS updated_at TIMESTAMPTZ DEFAULT NOW();

CREATE TABLE IF NOT EXISTS public.homework_activity_log (
  id                UUID DEFAULT gen_random_uuid() PRIMARY KEY,
  homework_id       UUID, -- not FK'd: a 'deleted' row must survive the homework row itself being gone
  class             TEXT NOT NULL,
  subject           TEXT,
  description       TEXT NOT NULL,
  due_date          DATE NOT NULL,
  action            TEXT NOT NULL CHECK (action IN ('created','updated','deleted')),
  performed_by      UUID REFERENCES public.employees(id),
  performed_by_name TEXT, -- snapshot at the time of action, so the name shown doesn't depend on a later employees lookup
  performed_at      TIMESTAMPTZ DEFAULT NOW()
);
CREATE INDEX IF NOT EXISTS idx_homework_activity_log_homework ON public.homework_activity_log (homework_id);
CREATE INDEX IF NOT EXISTS idx_homework_activity_log_class    ON public.homework_activity_log (class);

-- Same posture as notebook_log/student_daily_log: mobile (anon) only ever
-- reaches this table through the SECURITY DEFINER RPCs below, never direct
-- table access. Admin panel keeps full access via authenticated + is_admin_user().
ALTER TABLE public.homework_activity_log ENABLE ROW LEVEL SECURITY;
CREATE POLICY "admin staff manage homework_activity_log" ON public.homework_activity_log
  FOR ALL TO authenticated USING (public.is_admin_user()) WITH CHECK (public.is_admin_user());
REVOKE ALL ON public.homework_activity_log FROM anon;

-- create_homework: unchanged "any teacher, any class" rule - now also logs
-- the creation. RETURNS void is unchanged (CREATE OR REPLACE can't change a
-- function's return type); the new homework row's id is only needed inside
-- this function body to log it, captured via RETURNING ... INTO.
CREATE OR REPLACE FUNCTION public.create_homework(
  p_employee_id uuid, p_session_token text,
  p_class_name text, p_subject text, p_description text, p_due_date date
) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'extensions'
AS $$
DECLARE
  v_id   uuid;
  v_name text;
BEGIN
  IF NOT public.verify_mobile_session('teacher', p_employee_id, p_session_token) THEN
    RAISE EXCEPTION 'Not authorized';
  END IF;

  INSERT INTO public.homework (class, subject, description, due_date, created_by)
  VALUES (p_class_name, p_subject, p_description, p_due_date, p_employee_id)
  RETURNING id INTO v_id;

  SELECT name INTO v_name FROM public.employees WHERE id = p_employee_id;
  INSERT INTO public.homework_activity_log
    (homework_id, class, subject, description, due_date, action, performed_by, performed_by_name)
  VALUES (v_id, p_class_name, p_subject, p_description, p_due_date, 'created', p_employee_id, v_name);
END;
$$;
REVOKE ALL ON FUNCTION public.create_homework(uuid, text, text, text, text, date) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.create_homework(uuid, text, text, text, text, date) TO anon;

-- update_homework: own-record only (created_by must match the caller) -
-- same ownership shape as syllabus, not class-gated. Class itself is not
-- editable (matches the Add sheet, which locks class+subject together via
-- the Timetable-driven picker - moving classes is a delete+recreate).
CREATE OR REPLACE FUNCTION public.update_homework(
  p_employee_id uuid, p_session_token text, p_homework_id uuid,
  p_subject text, p_description text, p_due_date date
) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'extensions'
AS $$
DECLARE
  v_class text;
  v_name  text;
BEGIN
  IF NOT public.verify_mobile_session('teacher', p_employee_id, p_session_token) THEN
    RAISE EXCEPTION 'Not authorized';
  END IF;

  UPDATE public.homework
  SET subject = p_subject, description = p_description, due_date = p_due_date, updated_at = now()
  WHERE id = p_homework_id AND created_by = p_employee_id
  RETURNING class INTO v_class;

  IF v_class IS NULL THEN
    RAISE EXCEPTION 'Not authorized';
  END IF;

  SELECT name INTO v_name FROM public.employees WHERE id = p_employee_id;
  INSERT INTO public.homework_activity_log
    (homework_id, class, subject, description, due_date, action, performed_by, performed_by_name)
  VALUES (p_homework_id, v_class, p_subject, p_description, p_due_date, 'updated', p_employee_id, v_name);
END;
$$;
REVOKE ALL ON FUNCTION public.update_homework(uuid, text, uuid, text, text, date) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.update_homework(uuid, text, uuid, text, text, date) TO anon;

-- delete_homework: own-record only. Logs the full snapshot BEFORE deleting,
-- so "what was deleted" is still readable afterward.
CREATE OR REPLACE FUNCTION public.delete_homework(p_employee_id uuid, p_session_token text, p_homework_id uuid)
RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'extensions'
AS $$
DECLARE
  v_row  public.homework%ROWTYPE;
  v_name text;
BEGIN
  IF NOT public.verify_mobile_session('teacher', p_employee_id, p_session_token) THEN
    RAISE EXCEPTION 'Not authorized';
  END IF;

  SELECT * INTO v_row FROM public.homework WHERE id = p_homework_id AND created_by = p_employee_id;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Not authorized';
  END IF;

  SELECT name INTO v_name FROM public.employees WHERE id = p_employee_id;
  INSERT INTO public.homework_activity_log
    (homework_id, class, subject, description, due_date, action, performed_by, performed_by_name)
  VALUES (v_row.id, v_row.class, v_row.subject, v_row.description, v_row.due_date, 'deleted', p_employee_id, v_name);

  DELETE FROM public.homework WHERE id = p_homework_id;
END;
$$;
REVOKE ALL ON FUNCTION public.delete_homework(uuid, text, uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.delete_homework(uuid, text, uuid) TO anon;

-- fetch_homework_activity: p_class_name NULL = "Mine" (every action this
-- teacher has personally performed, any class); p_class_name given = "Class
-- Overview" (every action anyone performed on that class) - same Mine/Class
-- Overview split the Homework page's tabs already use, gated the same way
-- fetch_homework_for_class is (is_teacher_of_class server-side).
CREATE OR REPLACE FUNCTION public.fetch_homework_activity(
  p_employee_id uuid, p_session_token text, p_class_name text DEFAULT NULL
) RETURNS SETOF public.homework_activity_log
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'extensions'
AS $$
BEGIN
  IF NOT public.verify_mobile_session('teacher', p_employee_id, p_session_token) THEN
    RAISE EXCEPTION 'Not authorized';
  END IF;

  IF p_class_name IS NULL THEN
    RETURN QUERY
      SELECT * FROM public.homework_activity_log
      WHERE performed_by = p_employee_id
      ORDER BY performed_at DESC;
  ELSE
    IF NOT public.is_teacher_of_class(p_employee_id, p_class_name) THEN
      RAISE EXCEPTION 'Not authorized';
    END IF;
    RETURN QUERY
      SELECT * FROM public.homework_activity_log
      WHERE class = p_class_name
      ORDER BY performed_at DESC;
  END IF;
END;
$$;
REVOKE ALL ON FUNCTION public.fetch_homework_activity(uuid, text, text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.fetch_homework_activity(uuid, text, text) TO anon;
