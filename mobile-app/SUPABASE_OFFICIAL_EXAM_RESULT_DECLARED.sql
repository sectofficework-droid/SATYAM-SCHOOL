-- REQ-FEAT (2026-12-01) - user: "FIX TEACHER APP" item 4 (Exam and Marks):
-- "Once the result is declared, mark entry should automatically be locked.
-- After result declaration, marks can only be modified through the website
-- by an administrator. Teachers should no longer be able to modify marks
-- through the application." Scoped with the user via AskUserQuestion: per
-- exam overall (all classes lock together, not per-class), Official Exams
-- only - NOT teacher-created Monthly Tests (the `exams` table), which are
-- informal/teacher-run and have no declare-result concept at all.

ALTER TABLE public.official_exams
  ADD COLUMN IF NOT EXISTS result_declared boolean NOT NULL DEFAULT false,
  ADD COLUMN IF NOT EXISTS result_declared_at timestamptz,
  ADD COLUMN IF NOT EXISTS result_declared_by uuid REFERENCES public.admin_users(id);

-- Server-side enforcement (not just a hidden mobile UI) - the whole point of
-- "teachers should no longer be able to modify marks through the
-- application" is that it can't be bypassed by calling the RPC directly.
-- Live-verified (2026-12-01): temporarily declared a real exam, confirmed
-- this RPC now raises 'result_declared' for it, reset the flag back to
-- false afterward - zero residue.
CREATE OR REPLACE FUNCTION public.save_official_marks_batch(p_employee_id uuid, p_session_token text, p_exam_id uuid, p_class_name text, p_subject text, p_marks jsonb)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'extensions'
AS $function$
DECLARE
  v_max_marks numeric;
  v_bad_count int;
  v_declared boolean;
BEGIN
  IF NOT public.verify_mobile_session('teacher', p_employee_id, p_session_token) THEN
    RAISE EXCEPTION 'Not authorized';
  END IF;

  SELECT result_declared INTO v_declared FROM public.official_exams WHERE id = p_exam_id;
  IF v_declared THEN
    RAISE EXCEPTION 'result_declared';
  END IF;

  SELECT max_marks INTO v_max_marks FROM public.official_exam_subject_config
    WHERE exam_id = p_exam_id AND class_name = p_class_name AND subject_name = p_subject;
  v_max_marks := COALESCE(v_max_marks, 100);

  SELECT count(*) INTO v_bad_count FROM jsonb_array_elements(p_marks) AS m
    WHERE (m->>'marks_obtained')::numeric < 0 OR (m->>'marks_obtained')::numeric > v_max_marks;
  IF v_bad_count > 0 THEN
    RAISE EXCEPTION 'marks_out_of_range';
  END IF;

  INSERT INTO public.official_exam_marks (exam_id, student_id, class_name, subject_name, marks_obtained, entered_by, is_absent)
  SELECT p_exam_id, (m->>'student_id')::uuid, p_class_name, p_subject, (m->>'marks_obtained')::numeric, p_employee_id,
         COALESCE((m->>'is_absent')::boolean, false)
  FROM jsonb_array_elements(p_marks) AS m
  ON CONFLICT (exam_id, student_id, subject_name) DO UPDATE
    SET marks_obtained = EXCLUDED.marks_obtained, entered_by = EXCLUDED.entered_by, updated_at = now(), is_absent = EXCLUDED.is_absent;
END;
$function$;
