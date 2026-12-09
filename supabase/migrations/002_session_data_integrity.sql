-- =============================================================================
-- Migration: 002_session_data_integrity.sql
-- Description: Milestone 5.0 session data-integrity columns.
--
--   * data_source            - 'demo' (simulated) or 'hardware' (glove).
--   * pause_intervals        - JSON array of {"start","end"} ISO-8601 pairs.
--   * active_duration_seconds- monitoring time excluding pauses.
--   * reading_count          - number of readings the uploading device sent.
--   * readings_complete      - true once the uploaded readings were verified.
--
-- STATUS: PREPARED, NOT APPLIED. Review and apply manually only after
-- explicit approval.
--
-- COMPANION SCRIPTS (not part of this migration, not run automatically):
--   * supabase/manual/002_session_data_integrity_index.sql
--       Performance index on sensor_readings, built with
--       CREATE INDEX CONCURRENTLY. It cannot run inside a transaction, so it
--       is kept out of this file. Run it AFTER this migration.
--   * supabase/manual/002_session_data_integrity_rollback.sql
--       Reverses this migration. Read its warnings first.
--
-- SAFETY
--   * Additive only: no column, row, index or policy is dropped or rewritten.
--     No INSERT, UPDATE or DELETE statement is issued against existing data.
--   * Safe to re-run: columns use ADD COLUMN IF NOT EXISTS and each
--     constraint is added only if a constraint with that name does not
--     already exist ON public.monitoring_sessions.
--   * Existing rows: data_source becomes 'demo' through the column default.
--     This is correct because Hardware Mode could not record sessions before
--     Milestone 5.0 (it requires calibrated glove firmware), so every
--     existing session was produced by Demo Mode.
--   * pause_intervals, active_duration_seconds, reading_count and
--     readings_complete stay NULL for existing rows, meaning "not recorded"
--     (legacy). The app treats NULL readings_complete as unverified legacy
--     data, not as incomplete.
--   * sensor_readings is not touched by this file.
--   * Wrapped in a transaction: either everything applies or nothing does.
-- =============================================================================

BEGIN;

-- -----------------------------------------------------------------------------
-- 1. monitoring_sessions: new columns
-- -----------------------------------------------------------------------------
ALTER TABLE public.monitoring_sessions
    ADD COLUMN IF NOT EXISTS data_source TEXT NOT NULL DEFAULT 'demo',
    ADD COLUMN IF NOT EXISTS pause_intervals JSONB,
    ADD COLUMN IF NOT EXISTS active_duration_seconds INTEGER,
    ADD COLUMN IF NOT EXISTS reading_count INTEGER,
    ADD COLUMN IF NOT EXISTS readings_complete BOOLEAN;

-- -----------------------------------------------------------------------------
-- 2. monitoring_sessions: constraints
-- -----------------------------------------------------------------------------
-- Each constraint is added only when no constraint with the same name exists
-- on public.monitoring_sessions (checked by name AND table), so re-running
-- this migration is harmless.
DO $$
BEGIN
    IF NOT EXISTS (
        SELECT 1 FROM pg_constraint
        WHERE conname = 'monitoring_sessions_data_source_check'
          AND conrelid = 'public.monitoring_sessions'::regclass
    ) THEN
        ALTER TABLE public.monitoring_sessions
            ADD CONSTRAINT monitoring_sessions_data_source_check
            CHECK (data_source IN ('demo', 'hardware'));
    END IF;

    IF NOT EXISTS (
        SELECT 1 FROM pg_constraint
        WHERE conname = 'monitoring_sessions_reading_count_check'
          AND conrelid = 'public.monitoring_sessions'::regclass
    ) THEN
        ALTER TABLE public.monitoring_sessions
            ADD CONSTRAINT monitoring_sessions_reading_count_check
            CHECK (reading_count IS NULL OR reading_count >= 0);
    END IF;

    IF NOT EXISTS (
        SELECT 1 FROM pg_constraint
        WHERE conname = 'monitoring_sessions_active_duration_check'
          AND conrelid = 'public.monitoring_sessions'::regclass
    ) THEN
        ALTER TABLE public.monitoring_sessions
            ADD CONSTRAINT monitoring_sessions_active_duration_check
            CHECK (active_duration_seconds IS NULL OR active_duration_seconds >= 0);
    END IF;

    IF NOT EXISTS (
        SELECT 1 FROM pg_constraint
        WHERE conname = 'monitoring_sessions_pause_intervals_check'
          AND conrelid = 'public.monitoring_sessions'::regclass
    ) THEN
        ALTER TABLE public.monitoring_sessions
            ADD CONSTRAINT monitoring_sessions_pause_intervals_check
            CHECK (pause_intervals IS NULL OR jsonb_typeof(pause_intervals) = 'array');
    END IF;
END
$$;

-- -----------------------------------------------------------------------------
-- 3. Column documentation (COMMENT ON is idempotent)
-- -----------------------------------------------------------------------------
COMMENT ON COLUMN public.monitoring_sessions.data_source IS
    'Origin of the readings: demo (simulated Demo Mode data) or hardware (glove). Existing rows default to demo.';
COMMENT ON COLUMN public.monitoring_sessions.pause_intervals IS
    'JSON array of {start, end} ISO-8601 pause intervals; NULL = not recorded (legacy).';
COMMENT ON COLUMN public.monitoring_sessions.active_duration_seconds IS
    'Monitoring time excluding pauses; duration_seconds remains wall-clock time.';
COMMENT ON COLUMN public.monitoring_sessions.reading_count IS
    'Number of readings sent by the uploading device; used to verify completeness.';
COMMENT ON COLUMN public.monitoring_sessions.readings_complete IS
    'TRUE after the uploaded readings were verified; FALSE while an upload is unfinished; NULL = legacy row.';

COMMIT;

-- -----------------------------------------------------------------------------
-- Verification queries (read-only; run after applying):
--   SELECT data_source, count(*) FROM public.monitoring_sessions GROUP BY 1;
--   SELECT count(*) FROM public.monitoring_sessions WHERE readings_complete IS FALSE;
--   SELECT conname, pg_get_constraintdef(oid) FROM pg_constraint
--    WHERE conrelid = 'public.monitoring_sessions'::regclass AND contype = 'c';
-- -----------------------------------------------------------------------------
