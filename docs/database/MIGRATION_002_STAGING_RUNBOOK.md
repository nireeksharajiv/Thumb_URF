# Migration 002 — Staging Verification Runbook

Purpose: verify Milestone 5.0 migration 002, its index script, its rollback
and the app's upload-integrity behaviour on a **staging** Supabase project
before anything is applied to production.

Every step here runs against the staging project only. Production is not
touched by any step in this document.

Files involved:

| File | Role |
|---|---|
| `supabase/migrations/001_initial_schema.sql` | Base schema (staging setup) |
| `supabase/migrations/002_session_data_integrity.sql` | Migration under test |
| `supabase/manual/002_session_data_integrity_index.sql` | Concurrent index (run alone) |
| `supabase/manual/002_session_data_integrity_rollback.sql` | Rollback under test |
| `supabase/manual/staging/m5_staging_rls_integrity_test.sql` | RLS / integrity test (staging only) |

Record each result in the table at the end.

---

## 0. Create and identify the staging project

1. In the Supabase dashboard, create a **new, separate project** (for
   example `thumbtrace-staging`). Billing depends on your organisation's
   plan; check before creating.
2. Write down both project refs (the `xxxx` in `https://xxxx.supabase.co`):
   - Production ref: `________`
   - Staging ref: `________`
   They must differ. Before every step below, confirm the dashboard and the
   SQL editor show the **staging** ref.
3. In the staging SQL editor, mark the database as staging. **Never run this
   in production.**

   ```sql
   CREATE SCHEMA IF NOT EXISTS staging_only_marker;
   COMMENT ON SCHEMA staging_only_marker IS 'Marks this database as STAGING. Never create in production.';
   ```

   The test script refuses to run where this schema does not exist.

## 1. Build the pre-migration state

1. Run the whole of `001_initial_schema.sql` in the staging SQL editor.
2. Create two test users (Authentication → Users → Add user, auto-confirm),
   e.g. `staging-a@…` and `staging-b@…`. Choose and keep the passwords
   yourself; they are only for staging.
3. Seed "existing" data as it looks before 002 (admin role, one statement).
   Replace the email first:

   ```sql
   -- Inserts nothing unless the staging marker schema exists.
   WITH u AS (
     SELECT id FROM auth.users
     WHERE email = 'REPLACE_WITH_STAGING_TEST_USER_A_EMAIL'
       AND EXISTS (SELECT 1 FROM pg_namespace WHERE nspname = 'staging_only_marker')
   ),
   s AS (
     INSERT INTO public.monitoring_sessions
       (id, user_id, started_at, ended_at, duration_seconds, movement_count,
        average_ip_angle, max_ip_angle, average_force, peak_force)
     SELECT 'e0000000-0000-4000-8000-000000000001', u.id,
            '2026-01-01T09:00:00Z', '2026-01-01T09:01:40Z', 100, 5, 30, 50, 2, 4
     FROM u
     RETURNING id
   )
   INSERT INTO public.sensor_readings (session_id, timestamp, ip_angle, mcp_angle, force, angular_velocity, motion_magnitude)
   SELECT s.id, '2026-01-01T09:00:00Z'::timestamptz + (g * interval '100 milliseconds'), 30, 20, 2, 10, 0.3
   FROM s, generate_series(0, 1499) AS g;   -- 1,500 readings: more than one page
   ```

4. Record the baseline (expect 1 session and 1,500 readings):

   ```sql
   SELECT (SELECT count(*) FROM public.monitoring_sessions) AS sessions,
          (SELECT count(*) FROM public.sensor_readings)     AS readings;
   ```

## 2. App before the migration (expected failure path)

Run the Milestone 5.0 build against **staging**, typing the staging values
yourself (never production's):

```powershell
flutter run --dart-define=SUPABASE_URL=https://<staging-ref>.supabase.co --dart-define=SUPABASE_ANON_KEY=<staging-anon-key>
```

1. Sign in as test user A. Record a ~10 s Demo Mode session and stop.
2. Expected: "Session saved on this device only"; the detail mentions the
   data-integrity migration. Sessions shows it as Sync failed/Pending.
3. The seeded cloud session (1,500 readings) opens in Analytics without an
   "incomplete" error (legacy row, returned unverified, all pages read).

## 3. Apply migration 002

1. Run the whole of `002_session_data_integrity.sql`.
2. Verify:

   ```sql
   -- Unchanged counts (compare with step 1.4)
   SELECT (SELECT count(*) FROM public.monitoring_sessions) AS sessions,
          (SELECT count(*) FROM public.sensor_readings)     AS readings;
   -- Seeded row got the defaults
   SELECT id, data_source, pause_intervals, active_duration_seconds, reading_count, readings_complete
   FROM public.monitoring_sessions WHERE id = 'e0000000-0000-4000-8000-000000000001';
   -- Four constraints
   SELECT conname FROM pg_constraint
   WHERE conrelid = 'public.monitoring_sessions'::regclass AND contype = 'c';
   -- Policies unchanged (7 for these two tables)
   SELECT tablename, policyname, cmd FROM pg_policies
   WHERE schemaname = 'public' AND tablename IN ('monitoring_sessions','sensor_readings');
   ```

   Expected: same counts; seeded row `demo` with NULLs; 4 constraints; same
   policies as before.
3. Run 002 a **second time**. Expected: completes without error, nothing
   changes (re-run safety).

## 4. Apply the index (alone)

1. In a new SQL editor tab, run only the `CREATE INDEX CONCURRENTLY …`
   statement from `002_session_data_integrity_index.sql`.
   - If the editor reports "cannot run inside a transaction block", note it
     (this is one of the open questions) and run the statement through
     `psql` against the staging connection string instead.
2. Run the validity query from that file. Expected: `indisvalid = true`.
3. Run the statement again. Expected: no-op.

## 5. RLS and integrity test (SQL)

1. Open `supabase/manual/staging/m5_staging_rls_integrity_test.sql`, replace
   the two placeholder emails with the staging test users.
2. Run the whole file in the staging SQL editor.
3. Expected result: an error reading
   `ALL MILESTONE 5.0 STAGING CHECKS PASSED (1-9). This error is intentional…`
   Any `FAIL n:` or `ABORTED:` message is a finding; record it.
4. Confirm nothing was left behind (expect 0):

   ```sql
   SELECT count(*) FROM public.monitoring_sessions WHERE id::text LIKE 'f5000000-%';
   ```

## 6. App after the migration

Same build and staging `--dart-define` values as step 2, signed in as user A.

| # | Action | Expected |
|---|---|---|
| 6.1 | Sessions → Sync All | Step 2's session becomes **Synced** |
| 6.2 | Record ~10 s, ~100 s (≈1,000 readings at 10 Hz) and ~5 min (≈3,000) Demo sessions; sync each | All **Synced** |
| 6.3 | Record a session with two pause/resume cycles; sync | Synced; Sessions shows active time |
| 6.4 | Run the check query below | 0 rows |
| 6.5 | Settings → Clear Cache (only after 6.4 shows 0 rows), then open the ~5 min session in Analytics | Loads from the cloud, no error; Demo banner shown |
| 6.6 | Record a ~5 min session, start Sync, switch off network mid-upload | Sync failed; session still on device |
| 6.7 | Run `SELECT id, reading_count, readings_complete FROM public.monitoring_sessions WHERE readings_complete IS FALSE;` | The 6.6 session may appear here (if the row was written before the cut) |
| 6.8 | Network back on → Sync All | Synced; 6.7 query returns 0 rows |
| 6.9 | Sign in as user B | None of user A's sessions visible |
| 6.10 | Sign out; record a Demo session | Saved and visible locally; no cloud calls needed |

Check query for 6.4 / 6.8 (verified sessions whose stored count differs):

```sql
SELECT s.id, s.reading_count, count(r.id) AS actual
FROM public.monitoring_sessions s
LEFT JOIN public.sensor_readings r ON r.session_id = s.id
WHERE s.readings_complete IS TRUE
GROUP BY s.id, s.reading_count
HAVING s.reading_count <> count(r.id);
```

```sql
-- Data-source and pause fields as written by the app
SELECT id, data_source, duration_seconds, active_duration_seconds,
       jsonb_array_length(pause_intervals) AS pauses, reading_count, readings_complete
FROM public.monitoring_sessions ORDER BY started_at DESC;
```

## 7. Rollback dry run (staging)

1. **Guard test.** Leave or create an incomplete upload (repeat 6.6 and stop
   before 6.8), confirm the 6.7 query returns a row, then run STEP 2 of the
   rollback file. Expected: `Rollback aborted: … readings_complete = FALSE`,
   and the columns are still present.
2. Resolve it (Sync All), confirm 6.7 returns 0 rows.
3. Run rollback STEP 0 queries and record counts.
4. Run rollback STEP 1 (the `DROP INDEX CONCURRENTLY` statement) alone.
5. Run rollback STEP 2 (the `BEGIN … COMMIT` block).
6. Run rollback STEP 3 checks. Expected: counts unchanged, columns gone,
   backup row count = session count, no `anon`/`authenticated` grants on the
   backup schema.
7. Run rollback STEP 2 again. Expected: fails on the existing backup table,
   nothing dropped (no-overwrite safeguard).
8. App check: syncing now fails with the migration-required message; local
   data kept.
9. Restore: re-run 002 and the index script, then Sync All. Expected:
   everything syncs again. (Backed-up metadata is not restored automatically.)

## 8. Migration history (optional; needs the Supabase CLI)

Only against staging (`supabase link --project-ref <staging-ref>`):

1. `supabase migration list` — note whether 001 and 002 appear as applied
   remotely, and whether the CLI accepts the `001_`/`002_` file names.
2. If they are not recorded: `supabase migration repair --status applied 001 002`.
3. `supabase db push --dry-run` — expected: nothing to apply.

This decides how production history must be handled.

---

## Results

| Step | Result (pass / fail / note) |
|---|---|
| 0 Staging identified, marker created | |
| 1 Baseline counts | |
| 2 Pre-migration app behaviour | |
| 3 002 applied, verified, re-run safe | |
| 4 Index valid, re-run safe, editor behaviour | |
| 5 RLS / integrity script | |
| 6.1–6.10 App checks | |
| 7 Rollback dry run incl. guard | |
| 8 Migration history | |
