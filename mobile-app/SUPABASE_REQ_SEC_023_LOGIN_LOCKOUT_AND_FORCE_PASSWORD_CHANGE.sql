-- REQ-SEC-023 (2026-12-07): the shared default password `Satyam@123` is
-- public (it's in multiple tracked SQL files, and the repo is currently
-- public on GitHub), teacher_login/student_login had zero rate limiting,
-- and there was no way to force a password change - 424/425 students and
-- 16/29 employees are still on the literal default right now. This
-- migration adds both missing pieces:
--
-- 1. Login rate limiting - same 5-fails/15-min-lockout shape already
--    proven for the kiosk admin PIN (verify_kiosk_admin_pin), including
--    the same `RAISE EXCEPTION 'locked_out:%'` format the Dart client
--    already knows how to parse (admin_pin_dialog.dart's
--    `RegExp(r'locked_out:(\d+)')`).
-- 2. must_change_password flag - set true right now only for accounts
--    actually on the shared default (everyone who already personalized
--    their password is left alone), defaulting true for every future
--    account too (new employees/students start on the same default).
--    teacher_login/student_login now return it; teacher_change_password/
--    student_change_password clear it on a successful change.

CREATE TABLE IF NOT EXISTS public.login_rate_limits (
  subject_type TEXT NOT NULL,
  identifier   TEXT NOT NULL,
  fail_count   INT NOT NULL DEFAULT 0,
  locked_until TIMESTAMPTZ,
  updated_at   TIMESTAMPTZ DEFAULT now(),
  PRIMARY KEY (subject_type, identifier)
);
ALTER TABLE public.login_rate_limits ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS "admin staff manage login_rate_limits" ON public.login_rate_limits;
CREATE POLICY "admin staff manage login_rate_limits" ON public.login_rate_limits
  FOR ALL TO authenticated USING (public.is_admin_user()) WITH CHECK (public.is_admin_user());
REVOKE ALL ON public.login_rate_limits FROM anon;

ALTER TABLE public.employees ADD COLUMN IF NOT EXISTS must_change_password BOOLEAN NOT NULL DEFAULT TRUE;
ALTER TABLE public.students  ADD COLUMN IF NOT EXISTS must_change_password BOOLEAN NOT NULL DEFAULT TRUE;

-- One-time backfill - only flags accounts currently sitting on the known
-- default; doesn't touch anyone who's already changed theirs.
UPDATE public.employees SET must_change_password = (app_password = crypt('Satyam@123', app_password));
UPDATE public.students  SET must_change_password = (app_password = crypt('Satyam@123', app_password));

CREATE OR REPLACE FUNCTION public.teacher_login(p_employee_id text, p_password text)
RETURNS json
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'extensions'
AS $function$
DECLARE
  v_emp        employees%ROWTYPE;
  v_cls_name   TEXT;
  v_sec_name   TEXT;
  v_section_id UUID;
  v_is_support BOOLEAN := FALSE;
  v_admin_role JSON;
  v_identifier TEXT := UPPER(TRIM(p_employee_id));
  v_fail_count INT;
  v_locked_until TIMESTAMPTZ;
  v_minutes_left INT;
BEGIN
  SELECT fail_count, locked_until INTO v_fail_count, v_locked_until
  FROM public.login_rate_limits WHERE subject_type = 'teacher' AND identifier = v_identifier;

  IF v_locked_until IS NOT NULL AND v_locked_until > now() THEN
    v_minutes_left := GREATEST(1, CEIL(EXTRACT(EPOCH FROM (v_locked_until - now())) / 60))::int;
    RAISE EXCEPTION 'locked_out:%', v_minutes_left;
  END IF;

  SELECT * INTO v_emp FROM employees
  WHERE UPPER(TRIM(emp_code)) = v_identifier
    AND app_password = crypt(p_password, app_password);

  IF NOT FOUND THEN
    INSERT INTO public.login_rate_limits (subject_type, identifier, fail_count, locked_until)
    VALUES ('teacher', v_identifier, 1, NULL)
    ON CONFLICT (subject_type, identifier) DO UPDATE SET
      fail_count   = CASE WHEN public.login_rate_limits.fail_count + 1 >= 5 THEN 0 ELSE public.login_rate_limits.fail_count + 1 END,
      locked_until = CASE WHEN public.login_rate_limits.fail_count + 1 >= 5 THEN now() + interval '15 minutes' ELSE NULL END,
      updated_at   = now();
    RETURN NULL;
  END IF;

  DELETE FROM public.login_rate_limits WHERE subject_type = 'teacher' AND identifier = v_identifier;

  v_section_id := v_emp.class_teacher_of_section_id;

  IF v_section_id IS NULL THEN
    SELECT section_id INTO v_section_id
    FROM section_supporting_teachers
    WHERE employee_id = v_emp.id
    ORDER BY created_at
    LIMIT 1;
    IF v_section_id IS NOT NULL THEN v_is_support := TRUE; END IF;
  END IF;

  IF v_section_id IS NOT NULL THEN
    SELECT c.name, sec.name INTO v_cls_name, v_sec_name
    FROM sections sec
    JOIN classes c ON c.id = sec.class_id
    WHERE sec.id = v_section_id;
  END IF;

  SELECT json_build_object('linked', true, 'adminUserId', au.id, 'tier', au.role)
  INTO v_admin_role
  FROM admin_users au
  WHERE au.id = v_emp.admin_user_id;

  RETURN json_build_object(
    'id',                          v_emp.id,
    'emp_code',                    v_emp.emp_code,
    'name',                        v_emp.name,
    'type',                        v_emp.type,
    'designation',                 v_emp.designation,
    'department',                  v_emp.department,
    'phone',                       v_emp.phone,
    'email',                       v_emp.email,
    'photo_url',                   v_emp.photo_url,
    'class_teacher_of_section_id', v_section_id,
    'is_supporting_teacher',       v_is_support,
    'subject_mappings',            v_emp.subject_mappings,
    'class_name',                  v_cls_name,
    'section_name',                v_sec_name,
    'admin_role',                  v_admin_role,
    'must_change_password',        v_emp.must_change_password,
    'session_token',               public.mint_mobile_session('teacher', v_emp.id)
  );
END;
$function$;

CREATE OR REPLACE FUNCTION public.student_login(p_enrollment_no text, p_password text)
RETURNS json
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'extensions'
AS $function$
DECLARE
  v_student    students%ROWTYPE;
  v_enrollment student_enrollments%ROWTYPE;
  v_cls_name   TEXT;
  v_sec_name   TEXT;
  v_identifier TEXT := TRIM(p_enrollment_no);
  v_fail_count INT;
  v_locked_until TIMESTAMPTZ;
  v_minutes_left INT;
BEGIN
  SELECT fail_count, locked_until INTO v_fail_count, v_locked_until
  FROM public.login_rate_limits WHERE subject_type = 'student' AND identifier = v_identifier;

  IF v_locked_until IS NOT NULL AND v_locked_until > now() THEN
    v_minutes_left := GREATEST(1, CEIL(EXTRACT(EPOCH FROM (v_locked_until - now())) / 60))::int;
    RAISE EXCEPTION 'locked_out:%', v_minutes_left;
  END IF;

  SELECT * INTO v_enrollment FROM student_enrollments
  WHERE enrollment_no::BIGINT = v_identifier::BIGINT;

  IF FOUND THEN
    SELECT * INTO v_student FROM students
    WHERE id = v_enrollment.student_id
      AND app_password = crypt(p_password, app_password);
  END IF;

  IF NOT FOUND THEN
    INSERT INTO public.login_rate_limits (subject_type, identifier, fail_count, locked_until)
    VALUES ('student', v_identifier, 1, NULL)
    ON CONFLICT (subject_type, identifier) DO UPDATE SET
      fail_count   = CASE WHEN public.login_rate_limits.fail_count + 1 >= 5 THEN 0 ELSE public.login_rate_limits.fail_count + 1 END,
      locked_until = CASE WHEN public.login_rate_limits.fail_count + 1 >= 5 THEN now() + interval '15 minutes' ELSE NULL END,
      updated_at   = now();
    RETURN NULL;
  END IF;

  DELETE FROM public.login_rate_limits WHERE subject_type = 'student' AND identifier = v_identifier;

  IF v_enrollment.class_id IS NOT NULL THEN
    SELECT c.name INTO v_cls_name FROM classes c WHERE c.id = v_enrollment.class_id;
  END IF;
  IF v_enrollment.section_id IS NOT NULL THEN
    SELECT sec.name INTO v_sec_name FROM sections sec WHERE sec.id = v_enrollment.section_id;
  END IF;

  RETURN json_build_object(
    'id',                   v_student.id,
    'first_name',           v_student.first_name,
    'last_name',             v_student.last_name,
    'grno',                 v_student.grno,
    'photo_url',            v_student.photo_url,
    'dob',                  v_student.dob,
    'gender',               v_student.gender,
    'father_name',          v_student.father_name,
    'mother_name',          v_student.mother_name,
    'mobile1',              v_student.mobile1,
    'address',              v_student.address,
    'enrollment_no',        v_enrollment.enrollment_no,
    'roll_no',              v_enrollment.roll_no,
    'class_id',             v_enrollment.class_id,
    'section_id',           v_enrollment.section_id,
    'class_name',           v_cls_name,
    'section_name',         v_sec_name,
    'must_change_password', v_student.must_change_password,
    'session_token',        public.mint_mobile_session('student', v_student.id)
  );
END;
$function$;

CREATE OR REPLACE FUNCTION public.teacher_change_password(p_employee_id text, p_old_password text, p_new_password text)
RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'extensions'
AS $function$
DECLARE v_ok BOOLEAN;
BEGIN
  SELECT EXISTS (
    SELECT 1 FROM employees WHERE id = p_employee_id::UUID AND app_password = crypt(p_old_password, app_password)
  ) INTO v_ok;
  IF NOT v_ok THEN RETURN FALSE; END IF;

  UPDATE employees SET app_password = crypt(p_new_password, gen_salt('bf')), must_change_password = FALSE, updated_at = now()
  WHERE id = p_employee_id::UUID;
  RETURN TRUE;
END;
$function$;

CREATE OR REPLACE FUNCTION public.student_change_password(p_student_id text, p_old_password text, p_new_password text)
RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'extensions'
AS $function$
DECLARE v_ok BOOLEAN;
BEGIN
  SELECT EXISTS (
    SELECT 1 FROM students WHERE id = p_student_id::UUID AND app_password = crypt(p_old_password, app_password)
  ) INTO v_ok;
  IF NOT v_ok THEN RETURN FALSE; END IF;

  UPDATE students SET app_password = crypt(p_new_password, gen_salt('bf')), must_change_password = FALSE, updated_at = now()
  WHERE id = p_student_id::UUID;
  RETURN TRUE;
END;
$function$;
