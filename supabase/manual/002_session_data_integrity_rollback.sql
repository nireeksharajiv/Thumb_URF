-- =============================================================================
-- Manual script: 002_session_data_integrity_rollback.sql
-- Reverses: supabase/migrations/002_session_data_integrity.sql
--           supabase/manual/002_session_data_integrity_index.sql
--
-- STATUS: PREPARED, NOT APPLIED. DO NOT RUN without explicit approval.
--
-- ============================ WARNINGS =======================================
-- 1. ROLLBACK REMOVES SESSION METADATA FROM THE CLOUD.
--    Dropping the columns deletes, for every cloud session:
--      * data_source            - glove recordings can no longer be told apart
--                                 from Demo Mode sessions; every session will
--                                 read back as demo.
--      * pause_intervals        - pause history.
--      * active_duration_seconds- pause-aware durations.
--      * reading_count / readings_complete - upload verification state.
--    Copies stored on users' devices are not affected.
--    sensor_readings rows are NOT modified or deleted by this script.
--
-- 2. INCOMPLETE UPLOADS MUST BE RESOLVED FIRST.
--    Sessions with readings_complete = FALSE hold partial readings. Once the
--    column is dropped, partial data becomes indistinguishable from complete
--    data. Before rolling back, list them (STEP 0) and either re-sync them
--    from the recording device until they are verified, or delete them with
--    the owner's agreement. STEP 2 refuses to run while any remain.
--
-- 3. THE BACKUP TABLE MUST BE RETAINED AND PROTECTED.
--    STEP 2 first copies the new column values into
--    migration_backup.monitoring_sessions_m5. That table is the ONLY
--    remaining cloud copy of the removed metadata:
--      * Do not drop it until the rollback decision is final and the data is
--        no longer needed (or has been re-applied).
--      * It lives in a separate schema that is not exposed through the
--        Supabase API, all privileges are revoked from anon / authenticated /
--        PUBLIC, and row level security is enabled with no policies, so only
--        database administrators can read it.
--      * Include it in database backups; treat it as user data.
--
-- 4. ROLL BACK THE APP TOGETHER WITH THE DATABASE.
--    App builds from Milestone 5.0 write these columns. With the columns
--    gone, their cloud uploads fail ("migration required"); sessions remain
--    on the device as pending sync, so no data is lost, but nothing uploads
--    until the migration is re-applied or the app is rolled back.
--
-- 5. Re-applying migration 002 later recreates the columns with defaults
--    (data_source = 'demo', others NULL). Restoring the backed-up values
--    would require a separate, reviewed UPDATE from the backup table.
-- =============================================================================


-- =============================================================================
-- STEP 0 - PRE-CHECKS (read-only). Review the results before continuing.
-- =============================================================================
-- Incomplete uploads (must be zero before STEP 2):
--   SELECT id, user_id, started_at, reading_count
--   FROM public.monitoring_sessions
--   WHERE readings_complete IS FALSE;
--
-- Metadata that will be removed:
--   SELECT data_source, count(*) FROM public.monitoring_sessions GROUP BY 1;
--   SELECT count(*) FROM public.monitoring_sessions WHERE pause_intervals IS NOT NULL;
--
-- Baseline counts (compare after rollback; they must not change):
--   SELECT (SELECT count(*) FROM public.monitoring_sessions) AS sessions,
--          (SELECT count(*) FROM public.sensor_readings)     AS readings;


-- =============================================================================
-- STEP 1 - DROP THE INDEX. Run ON ITS OWN, OUTSIDE A TRANSACTION.
-- =============================================================================
-- DROP INDEX CONCURRENTLY cannot run inside a transaction block. Run this
-- single statement by itself. Safe to re-run. Removing an index never
-- modifies rows.

DROP INDEX CONCURRENTLY IF EXISTS public.idx_sensor_readings_session_timestamp;


-- =============================================================================
-- STEP 2 - BACK UP AND DROP THE COLUMNS. Run as one transaction, separately
-- from STEP 1.
-- =============================================================================
-- If the backup table already exists (a previous partial attempt), CREATE
-- TABLE fails and the whole transaction is rolled back, so an existing
-- backup is never overwritten and no column is dropped. Inspect the old
-- backup, preserve it under another name if needed, then retry.

BEGIN;

-- 2.0 Block concurrent writes to monitoring_sessions for the rest of this
--     transaction (reads still work), so no upload can mark a session
--     incomplete between the check in 2a and the column drop in 2c.
--     Waits for in-flight writes to finish first.
LOCK TABLE public.monitoring_sessions IN EXCLUSIVE MODE;

-- 2a. Refuse to continue while incomplete uploads exist (see WARNING 2).
DO $$
DECLARE
    incomplete_count INTEGER;
BEGIN
    SELECT count(*) INTO incomplete_count
    FROM public.monitoring_sessions
    WHERE readings_complete IS FALSE;

    IF incomplete_count > 0 THEN
        RAISE EXCEPTION
            'Rollback aborted: % session(s) have readings_complete = FALSE. Resolve them first (see STEP 0).',
            incomplete_count;
    END IF;
END
$$;

-- 2b. Protected backup of the metadata that is about to be removed.
CREATE SCHEMA IF NOT EXISTS migration_backup;
REVOKE ALL ON SCHEMA migration_backup FROM PUBLIC;
REVOKE ALL ON SCHEMA migration_backup FROM anon, authenticated;

CREATE TABLE migration_backup.monitoring_sessions_m5 AS
SELECT
    id,
    user_id,
    data_source,
    pause_intervals,
    active_duration_seconds,
    reading_count,
    readings_complete,
    now() AS backed_up_at
FROM public.monitoring_sessions;

REVOKE ALL ON TABLE migration_backup.monitoring_sessions_m5 FROM PUBLIC;
REVOKE ALL ON TABLE migration_backup.monitoring_sessions_m5 FROM anon, authenticated;
ALTER TABLE migration_backup.monitoring_sessions_m5 ENABLE ROW LEVEL SECURITY;

COMMENT ON TABLE migration_backup.monitoring_sessions_m5 IS
    'Backup of Milestone 5.0 session metadata taken before rolling back migration 002. Retain and protect; only cloud copy of this data.';

-- 2c. Remove the constraints and columns added by migration 002.
--     (Dropping a column also drops constraints that depend on it; the
--     explicit DROP CONSTRAINT statements make the intent clear.)
ALTER TABLE public.monitoring_sessions
    DROP CONSTRAINT IF EXISTS monitoring_sessions_data_source_check,
    DROP CONSTRAINT IF EXISTS monitoring_sessions_reading_count_check,
    DROP CONSTRAINT IF EXISTS monitoring_sessions_active_duration_check,
    DROP CONSTRAINT IF EXISTS monitoring_sessions_pause_intervals_check,
    DROP COLUMN IF EXISTS data_source,
    DROP COLUMN IF EXISTS pause_intervals,
    DROP COLUMN IF EXISTS active_duration_seconds,
    DROP COLUMN IF EXISTS reading_count,
    DROP COLUMN IF EXISTS readings_complete;

COMMIT;


-- =============================================================================
-- STEP 3 - VERIFY (read-only)
-- =============================================================================
--   -- Row counts unchanged from STEP 0:
--   SELECT (SELECT count(*) FROM public.monitoring_sessions) AS sessions,
--          (SELECT count(*) FROM public.sensor_readings)     AS readings;
--
--   -- Columns gone:
--   SELECT column_name FROM information_schema.columns
--   WHERE table_schema = 'public' AND table_name = 'monitoring_sessions'
--     AND column_name IN ('data_source','pause_intervals','active_duration_seconds',
--                         'reading_count','readings_complete');   -- expect 0 rows
--
--   -- Backup present, complete and not API-accessible:
--   SELECT count(*) FROM migration_backup.monitoring_sessions_m5;  -- = sessions
--   SELECT grantee, privilege_type FROM information_schema.role_table_grants
--   WHERE table_schema = 'migration_backup';  -- expect no anon/authenticated rows
--
--   -- RLS on the application tables unchanged:
--   SELECT tablename, policyname, cmd FROM pg_policies
--   WHERE schemaname = 'public' AND tablename IN ('monitoring_sessions','sensor_readings');
--
--   -- If PostgREST still reports the old columns, reload its schema cache:
--   NOTIFY pgrst, 'reload schema';
-- =============================================================================
