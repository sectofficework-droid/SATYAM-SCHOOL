-- BUGFIX (2026-12-01) - found while live-verifying the new Teacher "Tasks"
-- module merge (item 6 of "FIX TEACHER APP"). Pre-existing, unrelated to
-- today's app changes: fetch_my_daily_tasks referenced a column that does
-- not exist on daily_task_targets (tgt.task_id), so the RPC always raised
-- a SQL error and "Regular Tasks" failed to load for every teacher, always.
-- Actual column is daily_task_id. Live-verified after the fix: RPC returns
-- rows correctly for the QA test account.

CREATE OR REPLACE FUNCTION public.fetch_my_daily_tasks(p_employee_id uuid, p_session_token text)
 RETURNS TABLE(id uuid, title text, description text)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'extensions'
AS $function$
BEGIN
  IF NOT public.verify_mobile_session('teacher', p_employee_id, p_session_token) THEN
    RAISE EXCEPTION 'Not authorized';
  END IF;
  RETURN QUERY
    SELECT dt.id, dt.title, dt.description
    FROM public.daily_tasks dt
    WHERE dt.active = true
      AND (
        dt.target_type = 'all'
        OR EXISTS (SELECT 1 FROM public.daily_task_targets tgt WHERE tgt.daily_task_id = dt.id AND tgt.employee_id = p_employee_id)
      )
    ORDER BY dt.created_at ASC;
END;
$function$;
