-- Student-facing read access to student_daily_log/notebook_log (2026-12-07).
-- Both tables already exist (REQ-FEAT-017/020) and are filled in by
-- teachers; students had no way to see their own rows at all. Same
-- session-token-gated pattern as fetch_syllabus_for_student - filters
-- directly by student_id (both tables already carry it), no class lookup
-- needed. Read-only: no write RPC, students never edit these.

CREATE OR REPLACE FUNCTION public.fetch_my_daily_log(p_student_id uuid, p_session_token text)
RETURNS SETOF student_daily_log
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'extensions'
AS $$
BEGIN
  IF NOT public.verify_mobile_session('student', p_student_id, p_session_token) THEN
    RAISE EXCEPTION 'Not authorized';
  END IF;
  RETURN QUERY SELECT * FROM public.student_daily_log
    WHERE student_id = p_student_id
    ORDER BY date DESC, subject ASC;
END;
$$;

CREATE OR REPLACE FUNCTION public.fetch_my_notebook_log(p_student_id uuid, p_session_token text)
RETURNS SETOF notebook_log
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'extensions'
AS $$
BEGIN
  IF NOT public.verify_mobile_session('student', p_student_id, p_session_token) THEN
    RAISE EXCEPTION 'Not authorized';
  END IF;
  RETURN QUERY SELECT * FROM public.notebook_log
    WHERE student_id = p_student_id
    ORDER BY date DESC, subject ASC;
END;
$$;
