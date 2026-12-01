# REQ-FEAT-030 — Push notifications (Teacher + Student apps)

**Status:** PLANNING approved (2026-11-30, "approve plan"); DESIGN FIXED approved (2026-11-30,
"approve design"); CODING started (2026-11-30, "code it"). §J12B: MAJOR CHANGE — new external
service dependency [Firebase], new data model [`device_tokens`], new architecture components
[Supabase Edge Function, `pg_cron` job, DB triggers].

**Rollout step 1 progress (2026-11-30):** DB half done and live-verified —
`mobile-app/SUPABASE_DEVICE_TOKENS.sql` applied via Supabase MCP (`device_tokens` table, RLS
on, zero `anon`/`authenticated` grants confirmed via `information_schema.table_privileges`;
`register_device_token`/`unregister_device_token` RPCs). Exercised live with a self-contained
throwaway session (random subject id, no real user touched): unauthorized call correctly
raises `Not authorized`; a real register call inserts the row; re-registering the same
`fcm_token` under a different subject correctly re-points it (ON CONFLICT); unregister deletes
it. All test rows cleaned up afterward, zero residue in `device_tokens`/`mobile_sessions`.

**Blocked on the user for the rest of step 1:** the Flutter/Android client side (adding
`firebase_core`/`firebase_messaging`, calling `register_device_token`/`unregister_device_token`
from `auth_service.dart`) cannot be wired yet — applying the `google-services` Gradle plugin
with no `google-services.json` present breaks every mobile build (all 3 flavors) immediately,
not just at runtime. Needs the Firebase project created first (see "Next step" in chat).

**Origin:** user asked "does our teachers and student app push notification with notification
sound?" (2026-11-30). Confirmed by reading `pubspec.yaml` + `android/` + grepping the whole repo:
no `firebase_messaging`, no `flutter_local_notifications`, no `google-services.json`, no device-
token table — **zero push infrastructure exists today.** `documentation\PROJECT_CONTEXT.md:69`
and `BOOTSTRAP.md`'s architecture-drift table already recorded "Firebase Cloud Messaging — Not
implemented — in-app notifications only" as a known gap; this is that gap, now scoped into a
real plan. Also found live: `admin-panel/src/app/(dashboard)/fees/page.js:707` already has a
"Send Reminder" button whose manual-send branch is a stub —
`alert(...'(FCM integration pending)')` — confirming FCM was already the intended mechanism for
fee reminders specifically.

**Scope decided with user (bundled `AskUserQuestion`, 2026-11-30):**
- Push-enabled event types: **Notices, Student Alerts, Fee reminders, Exam reminders** (all four).
- Trigger model: **Automatic** — fires the moment the underlying row is created/sent, no extra
  manual step, *except* Fee reminders (see below — structurally manual already).
- Firebase: **new project**, created from scratch for this app.
- Platform: **Android only** — confirmed via `CLAUDE.md`/`BOOTSTRAP.md`, both apps ship as
  separate Android APKs (`com.satyamstars.teacher` / `com.satyamstars.student`); no iOS target
  exists, so no APNs work needed.
- Sound: default Android/FCM notification sound (no custom sound asset requested); can be
  swapped for a custom sound later via the same Notification Channel without re-architecting.

**One scope correction from the plain reading of the request:** Fee reminders cannot be a pure
"automatic on insert" trigger — there is no "reminder due" table. Today an admin opens
Fees → Send Reminder, picks recipients from the live incomplete-fee list, edits/accepts the
templated message, and clicks send (currently the stub alert). The automatic part for this type
is: the moment admin clicks that existing Send button, the push goes out immediately with no
extra new step — "automatic" relative to today's flow, which already is the trigger point.

## Architecture

**New external dependency:** Firebase (Cloud Messaging only — no other Firebase product).
Free tier, no per-message cost; this is the "recurring cost / external-service dependency" that
makes this a MAJOR change per §J12B even though no money changes hands.

### 1. Firebase project
- One new Firebase project. Add two Android apps to it: `com.satyamstars.teacher`,
  `com.satyamstars.student` (the Attendance kiosk flavor does not need push — it's a shared
  kiosk device, not a personal one, and has no login/session concept to target).
- Both package names can live in **one** `google-services.json` (Firebase supports multiple
  Android apps per project in a single config file) — drop it into `mobile-app/android/app/`.
- Generate a **service-account JSON** (Firebase Console → Project Settings → Service Accounts)
  for server-to-FCM auth (HTTP v1 API) — stored as a Supabase Edge Function secret, never in
  the repo.

### 2. New DB table — `device_tokens`
```
id            uuid primary key default gen_random_uuid()
subject_type  text check (subject_type in ('teacher','student'))
subject_id    uuid not null
fcm_token     text not null unique
platform      text not null default 'android'
created_at    timestamptz default now()
updated_at    timestamptz default now()
```
RLS enabled, no `anon`/`authenticated` direct grants (mobile never touches this table directly —
only through the two SECURITY DEFINER RPCs below, same Category-3 pattern as every other mobile
RPC post-REQ-SEC-002).

### 3. Two new RPCs (reuse `verify_mobile_session`, same pattern as `get_student_fees`)
- `register_device_token(p_subject_type, p_subject_id, p_session_token, p_fcm_token)` — called
  right after login and on `FirebaseMessaging.onTokenRefresh`. Upserts on `fcm_token` (one row
  per physical device-token, re-pointable to a new subject if the same device later logs in as
  someone else — e.g. a shared staff tablet).
- `unregister_device_token(p_fcm_token)` — called from `AuthService.signOut()` alongside the
  existing `revoke_mobile_session` call, so a signed-out device stops receiving that identity's
  pushes immediately.

### 4. Supabase Edge Function — `send-push`
Single chokepoint that knows how to talk to FCM (HTTP v1 API, service-account JSON secret).
Input: `{ targets: {subject_type, subject_id}[] | {audience: 'teachers'|'students'|'everyone'},
title, body, data }`. Looks up matching rows in `device_tokens`, sends to each token, logs/drops
dead tokens (FCM's `UNREGISTERED` response) by deleting that row — keeps the table self-cleaning
without a separate job.

### 5. Automatic triggers (Notices, Student Alerts)
- `AFTER INSERT ON notices` → Postgres trigger using `pg_net.http_post` (already available on
  Supabase, no new extension install beyond enabling it) calls `send-push` with the notice's
  `audience` mapped to `teachers`/`students`/`everyone`, title = notice title, body = notice
  content (truncated).
- `AFTER INSERT ON student_alerts` → same mechanism, targeted at the single `student_id`.

### 6. Exam reminders — new scheduled job, lead time set in admin web Settings
**Resolved 2026-11-30 (user: "exam reminder will be scheduled through admin web setting"):** the
lead time is not hardcoded — it's a new Settings field, same convention as every other
school-wide config value already in `school_profile` (`period_defs`, `fee_reminder_templates`,
etc.): add `exam_reminder_lead_days` (integer, e.g. default 1) to `school_profile`, editable via
a new field in the existing Settings page (admin panel), read fresh by the cron job on every run
— so changing it in Settings takes effect on the very next run with no redeploy.

Today exam reminders are computed **client-side** from `exams.date` every time Home loads —
there's no server-side "reminder fired" event to hang a trigger off. This needs a new
`pg_cron` job (daily, e.g. 07:00 IST) that reads `school_profile.exam_reminder_lead_days`, finds
exams whose date is exactly that many days out and not yet pushed, and calls `send-push` once
per affected class's student roster. Needs a small `exam_reminders_sent` marker (table or a
column on `exams`) so the same exam doesn't push twice across cron runs, and so a mid-week
change to the lead-days setting can't double-fire an exam that already got its reminder under
the old value.

### 7. Fee reminders — wire into the existing button
Replace the stub at `admin-panel/src/app/(dashboard)/fees/page.js:707`
(`alert(...'(FCM integration pending)')`) with a real call. Since `send-push` needs the service-
account secret (server-side only, never shipped to the browser), this goes through a thin new
Next.js API route (e.g. `/api/fees/send-reminder`) that the Fees page calls with the selected
student enrollment ids + the already-built `reminderMsg` text; the route calls the `send-push`
edge function server-to-server.

### 8. Flutter client (teacher + student flavors only)
- Add `firebase_core`, `firebase_messaging` to `pubspec.yaml`. Initialize in
  `app_bootstrap.dart`, gated so the kiosk flavor never initializes Firebase at all.
- Request Android 13+ `POST_NOTIFICATIONS` runtime permission on first login.
- On successful login (`_saveSession` in `auth_service.dart`), fetch the FCM token and call
  `register_device_token`; subscribe to `onTokenRefresh` for the life of the session.
- On `signOut()`, call `unregister_device_token` for the current device's token before the
  existing `revoke_mobile_session` call.
- Foreground messages: FCM does not auto-display a banner while the app is foregrounded on
  Android — need `flutter_local_notifications` + a Notification Channel (created once at
  startup) to show the heads-up banner + play the default sound when `onMessage` fires.
- Background/terminated: a required top-level `onBackgroundMessage` handler (system displays it
  automatically using the channel's sound once the channel exists).
- Tap-to-open: `onMessageOpenedApp` + the cold-start `getInitialMessage()` check, routing into
  the relevant tab (Notices / Alerts / Fee Status / exam reminder) based on the payload's `data`.

## Why this is MAJOR, not PATCH/MINOR (§J12B)
New external-service dependency (Firebase) + new data model (`device_tokens`) + new backend
architecture (Edge Function, `pg_net` trigger, `pg_cron` job) + a client-side permission prompt
users will see. None of today's approved behavior breaks, but real new infrastructure is added —
reopens DESIGN FIXED for this feature specifically, not the whole app.

## Rollout order (smallest safe increments)
1. Firebase project + `google-services.json` + `device_tokens` table + register/unregister RPCs
   + client registration wiring. Ship with **zero** triggers yet — verify a token actually lands
   in `device_tokens` after a real login before building anything that sends to it.
2. `send-push` edge function, manually invoked once via `curl`/Supabase dashboard against a real
   test token — confirm a real Android notification arrives with sound before wiring any trigger.
3. Notices trigger (simplest — existing insert path, existing audience field).
4. Student Alerts trigger.
5. Fee reminders button wiring (manual send, already has a UI and recipient list — just needs
   the real call replacing the stub).
6. Exam reminders cron job (most new moving parts — do last, once the rest is proven live).

## Open questions — RESOLVED
- Exam reminder lead time: **not hardcoded — a new admin-web Settings field
  (`school_profile.exam_reminder_lead_days`)**, resolved 2026-11-30. No remaining open questions;
  ready for "approve plan" → DESIGN FIXED.

## Verification plan (per §J12C)
- Level 3 (DB): confirm `device_tokens` row count increases after a real login, confirm a row is
  deleted after that user signs out.
- Level 4 (device): a real Android device/emulator with Google Play services must receive an
  actual system notification with sound for at least one event of each of the 4 types before
  this is called done — static/compile checks alone are not sufficient evidence for this feature.
- Level 5: confirm `device_tokens` has RLS enabled and zero `anon`/`authenticated` grants (same
  advisor check already run after every new mobile table since REQ-SEC-002).
