-- BUGFIX (2026-12-01) - root cause of "Admin tab not working" across almost
-- every Admin Workspace list/read screen (Students, Employees, Notices,
-- Queries, Tasks, Syllabus, Fee Structures, Attendance, etc.).
--
-- All 25 functions below were declared STABLE even though every one of them
-- calls verify_mobile_session(), which performs a sliding-session-renewal
-- UPDATE on mobile_sessions on every call (by design - see
-- SUPABASE_... mobile auth docs). STABLE promises Postgres/PostgREST the
-- function makes no writes, so calls were routed through a read-only
-- transaction - and the nested UPDATE then failed with:
--   PostgrestException(message: cannot execute UPDATE in a read-only
--   transaction, code: 25006, details: Method Not Allowed)
-- which every call site's generic catch-all swallowed into a plain
-- "Could not load students." (or equivalent) with no further detail.
--
-- Fix is purely declarative - correct the volatility to VOLATILE (what it
-- actually always was), no function body changes. Live-verified
-- (2026-12-01): staff_admin_students failed with the above error before
-- this fix and returned data normally after, called from the actual device
-- app (not just direct SQL, which runs outside PostgREST's read-only
-- routing and never reproduced this).

ALTER FUNCTION public.staff_admin_assets(p_employee_id uuid, p_session_token text) VOLATILE;
ALTER FUNCTION public.staff_admin_attendance_edit_requests(p_employee_id uuid, p_session_token text) VOLATILE;
ALTER FUNCTION public.staff_admin_class_attendance(p_employee_id uuid, p_session_token text, p_class text, p_date date) VOLATILE;
ALTER FUNCTION public.staff_admin_class_list(p_employee_id uuid, p_session_token text) VOLATILE;
ALTER FUNCTION public.staff_admin_classes(p_employee_id uuid, p_session_token text) VOLATILE;
ALTER FUNCTION public.staff_admin_current_academic_year(p_employee_id uuid, p_session_token text) VOLATILE;
ALTER FUNCTION public.staff_admin_employee_details(p_employee_id uuid, p_session_token text, p_target_id uuid) VOLATILE;
ALTER FUNCTION public.staff_admin_employee_search(p_employee_id uuid, p_session_token text, p_query text) VOLATILE;
ALTER FUNCTION public.staff_admin_employees(p_employee_id uuid, p_session_token text, p_search text) VOLATILE;
ALTER FUNCTION public.staff_admin_expenses(p_employee_id uuid, p_session_token text) VOLATILE;
ALTER FUNCTION public.staff_admin_fee_structures(p_employee_id uuid, p_session_token text) VOLATILE;
ALTER FUNCTION public.staff_admin_gr_book(p_employee_id uuid, p_session_token text, p_search text) VOLATILE;
ALTER FUNCTION public.staff_admin_inventory_items(p_employee_id uuid, p_session_token text) VOLATILE;
ALTER FUNCTION public.staff_admin_notices(p_employee_id uuid, p_session_token text) VOLATILE;
ALTER FUNCTION public.staff_admin_queries(p_employee_id uuid, p_session_token text) VOLATILE;
ALTER FUNCTION public.staff_admin_salary_payments(p_employee_id uuid, p_session_token text, p_from date, p_to date) VOLATILE;
ALTER FUNCTION public.staff_admin_section_list(p_employee_id uuid, p_session_token text, p_class_id uuid) VOLATILE;
ALTER FUNCTION public.staff_admin_student_details(p_employee_id uuid, p_session_token text, p_student_id uuid) VOLATILE;
ALTER FUNCTION public.staff_admin_students(p_employee_id uuid, p_session_token text, p_search text, p_class_id uuid) VOLATILE;
ALTER FUNCTION public.staff_admin_students_fees(p_employee_id uuid, p_session_token text, p_search text) VOLATILE;
ALTER FUNCTION public.staff_admin_syllabus(p_employee_id uuid, p_session_token text) VOLATILE;
ALTER FUNCTION public.staff_admin_syllabus_edit_requests(p_employee_id uuid, p_session_token text) VOLATILE;
ALTER FUNCTION public.staff_admin_tasks(p_employee_id uuid, p_session_token text) VOLATILE;
ALTER FUNCTION public.staff_admin_teacher_documents(p_employee_id uuid, p_session_token text, p_section text) VOLATILE;
ALTER FUNCTION public.staff_admin_users_list(p_employee_id uuid, p_session_token text) VOLATILE;
