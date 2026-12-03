-- ─────────────────────────────────────────────────────────────────────────────
-- maintenance_mode - single global on/off switch, same shape/RLS posture as
-- diagnostic_settings (SUPABASE_DIAGNOSTIC_REPORTS.sql): anon (mobile apps)
-- + authenticated can SELECT so every client can check it at startup;
-- only senior_admin/management can flip it (admin_has_role() from
-- SUPABASE_ADMIN_ROLE_ENFORCEMENT.sql - apply that first if it hasn't run).
--
-- No admin-panel toggle UI yet - flip it directly in SQL Editor for now:
--   UPDATE public.maintenance_mode SET enabled = true,  updated_by = 'you' WHERE id = 1;
--   UPDATE public.maintenance_mode SET enabled = false, updated_by = 'you' WHERE id = 1;
-- Checked once at app startup (lib/core/services/maintenance_service.dart),
-- not polled mid-session - an in-progress session won't be interrupted;
-- the NEXT app open (or tapping "Try Again" on the maintenance screen
-- itself) picks up the new state.
--
-- Run this in Supabase Dashboard -> SQL Editor.
-- ─────────────────────────────────────────────────────────────────────────────

CREATE TABLE IF NOT EXISTS public.maintenance_mode (
  id          INT PRIMARY KEY DEFAULT 1 CHECK (id = 1),
  enabled     BOOLEAN NOT NULL DEFAULT false,
  message     TEXT NOT NULL DEFAULT 'We are adding a few features for you. We''ll be right back shortly - thanks for your patience!',
  updated_by  TEXT,
  updated_at  TIMESTAMPTZ DEFAULT NOW()
);

INSERT INTO public.maintenance_mode (id, enabled) VALUES (1, false) ON CONFLICT (id) DO NOTHING;

ALTER TABLE public.maintenance_mode ENABLE ROW LEVEL SECURITY;

CREATE POLICY "anyone can read maintenance mode" ON public.maintenance_mode
  FOR SELECT TO anon, authenticated
  USING (true);

CREATE POLICY "admin staff toggle maintenance mode" ON public.maintenance_mode
  FOR UPDATE TO authenticated
  USING (public.admin_has_role(ARRAY['senior_admin','management']))
  WITH CHECK (public.admin_has_role(ARRAY['senior_admin','management']));
