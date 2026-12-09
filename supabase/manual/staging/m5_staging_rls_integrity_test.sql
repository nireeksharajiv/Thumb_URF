-- =============================================================================
-- STAGING ONLY: m5_staging_rls_integrity_test.sql
-- Milestone 5.0 / migration 002 - RLS and upload-integrity test.
--
-- Runs, as real `authenticated` users (RLS enforced), the same SQL the app
-- sends through PostgREST:
--   session upsert, reading delete, duplicate-ignore reading insert,
--   exact reading count, "mark complete" UPDATE ... RETURNING,
-- plus the new CHECK constraints, old-app-build compatibility, and
-- cross-user isolation.
--
-- SAFETY
--   * Refuses to run unless the schema `staging_only_marker` exists. Create
--     that schema ONLY in the staging project (see the runbook). Production
--     never has it, so the script aborts there before doing anything.
--   * The whole test is ONE statement (a DO block). It always ends by raising
--     an error on purpose, so PostgreSQL rolls back every change it made:
--       - success: "ALL MILESTONE 5.0 STAGING CHECKS PASSED ..."
--       - failure: "FAIL <n>: ..." or "ABORTED: ..."
--     Either way, no test data remains.
--
-- BEFORE RUNNING
--   1. Apply 001, 002 and the index script to the staging project.
--   2. Create two staging test users (Authentication > Users).
--   3. Replace the two placeholder emails below with those users' emails.
--   Run the whole file in the staging project's SQL editor.
-- =============================================================================

DO $m5$
DECLARE
    -- >>> EDIT THESE TWO LINES (staging test users) <<<
    user_a_email CONSTANT text := 'REPLACE_WITH_STAGING_TEST_USER_A_EMAIL';
    user_b_email CONSTANT text := 'REPLACE_WITH_STAGING_TEST_USER_B_EMAIL';

    user_a uuid;
    user_b uuid;
    sid        CONSTANT uuid := 'f5000000-0000-4000-8000-000000000001';
    legacy_sid CONSTANT uuid := 'f5000000-0000-4000-8000-000000000002';
    foreign_sid CONSTANT uuid := 'f5000000-0000-4000-8000-000000000003';
    r1 CONSTANT uuid := 'f5000000-0000-4000-8000-0000000000a1';
    r2 CONSTANT uuid := 'f5000000-0000-4000-8000-0000000000a2';
    r3 CONSTANT uuid := 'f5000000-0000-4000-8000-0000000000a3';
    n integer;
    v_id uuid;
    v_text text;
    v_bool boolean;
    v_int integer;
    i integer;
BEGIN
    -- -------------------------------------------------------------------------
    -- 0. Guards (run as the SQL editor's admin role)
    -- -------------------------------------------------------------------------
    IF NOT EXISTS (SELECT 1 FROM pg_namespace WHERE nspname = 'staging_only_marker') THEN
        RAISE EXCEPTION 'ABORTED: schema staging_only_marker not found. Run this only on the staging project.';
    END IF;

    SELECT id INTO user_a FROM auth.users WHERE email = user_a_email;
    SELECT id INTO user_b FROM auth.users WHERE email = user_b_email;
    IF user_a IS NULL OR user_b IS NULL OR user_a = user_b THEN
        RAISE EXCEPTION 'ABORTED: set user_a_email and user_b_email to two different existing staging test users.';
    END IF;

    IF NOT EXISTS (
        SELECT 1 FROM information_schema.columns
        WHERE table_schema = 'public' AND table_name = 'monitoring_sessions'
          AND column_name = 'readings_complete'
    ) THEN
        RAISE EXCEPTION 'ABORTED: migration 002 is not applied on this database.';
    END IF;

    IF EXISTS (SELECT 1 FROM public.monitoring_sessions WHERE id IN (sid, legacy_sid, foreign_sid)) THEN
        RAISE EXCEPTION 'ABORTED: test session ids already exist.';
    END IF;

    -- -------------------------------------------------------------------------
    -- Act as user A (RLS enforced from here on)
    -- -------------------------------------------------------------------------
    PERFORM set_config('request.jwt.claims',
        json_build_object('sub', user_a, 'role', 'authenticated')::text, true);
    PERFORM set_config('request.jwt.claim.sub', user_a::text, true);
    SET LOCAL ROLE authenticated;

    IF auth.uid() IS DISTINCT FROM user_a THEN
        RAISE EXCEPTION 'FAIL 0: auth.uid() does not resolve to user A.';
    END IF;

    -- 1. Session upsert, insert path then conflict-update path
    --    (app: upsert(row, onConflict: 'id') => ON CONFLICT (id) DO UPDATE)
    FOR i IN 1..2 LOOP
        INSERT INTO public.monitoring_sessions (
            id, user_id, started_at, ended_at, duration_seconds, movement_count,
            average_ip_angle, max_ip_angle, average_mcp_angle, max_mcp_angle,
            average_force, peak_force, average_angular_velocity, average_motion_magnitude,
            data_source, active_duration_seconds, pause_intervals,
            reading_count, readings_complete)
        VALUES (
            sid, user_a, '2026-01-01T00:00:00Z', '2026-01-01T00:10:00Z', 600, 3,
            30, 50, 20, 35, 2, 4, 12, 0.3,
            'hardware', 540,
            '[{"start":"2026-01-01T00:02:00Z","end":"2026-01-01T00:03:00Z"}]'::jsonb,
            3, false)
        ON CONFLICT (id) DO UPDATE SET
            movement_count = EXCLUDED.movement_count,
            data_source = EXCLUDED.data_source,
            active_duration_seconds = EXCLUDED.active_duration_seconds,
            pause_intervals = EXCLUDED.pause_intervals,
            reading_count = EXCLUDED.reading_count,
            readings_complete = EXCLUDED.readings_complete;
    END LOOP;
    SELECT count(*) INTO n FROM public.monitoring_sessions WHERE id = sid;
    IF n <> 1 THEN RAISE EXCEPTION 'FAIL 1: expected 1 session row, found %.', n; END IF;

    -- 2. Delete earlier readings (app: delete().eq('session_id', id))
    DELETE FROM public.sensor_readings WHERE session_id = sid;

    -- 3. Duplicate-ignore insert, sent twice to simulate a retried chunk
    --    (app: upsert(chunk, onConflict: 'id', ignoreDuplicates: true)).
    --    There is no UPDATE policy on sensor_readings; this must still work.
    FOR i IN 1..2 LOOP
        INSERT INTO public.sensor_readings
            (id, session_id, timestamp, ip_angle, mcp_angle, force, angular_velocity, motion_magnitude)
        VALUES
            (r1, sid, '2026-01-01T00:00:00.0Z', 20, 15, 1, 5, 0.1),
            (r2, sid, '2026-01-01T00:00:00.1Z', 21, 15, 1, 5, 0.1),
            (r3, sid, '2026-01-01T00:00:00.2Z', 22, 16, 1, 5, 0.1)
        ON CONFLICT (id) DO NOTHING;
    END LOOP;

    -- 4. Exact count (app: count(CountOption.exact).eq('session_id', id))
    SELECT count(*) INTO n FROM public.sensor_readings WHERE session_id = sid;
    IF n <> 3 THEN RAISE EXCEPTION 'FAIL 4: expected 3 readings after a retried chunk, found %.', n; END IF;

    -- 5. Mark complete and read the row back (app: update(...).select('id'))
    UPDATE public.monitoring_sessions SET readings_complete = true
    WHERE id = sid AND user_id = user_a
    RETURNING id INTO v_id;
    IF v_id IS NULL THEN RAISE EXCEPTION 'FAIL 5: owner could not mark the session complete.'; END IF;

    -- 6. New CHECK / NOT NULL constraints reject invalid values
    BEGIN
        UPDATE public.monitoring_sessions SET data_source = 'glove' WHERE id = sid;
        RAISE EXCEPTION 'FAIL 6a: invalid data_source accepted.';
    EXCEPTION WHEN check_violation THEN NULL;
    END;
    BEGIN
        UPDATE public.monitoring_sessions SET data_source = NULL WHERE id = sid;
        RAISE EXCEPTION 'FAIL 6b: NULL data_source accepted.';
    EXCEPTION WHEN not_null_violation THEN NULL;
    END;
    BEGIN
        UPDATE public.monitoring_sessions SET reading_count = -1 WHERE id = sid;
        RAISE EXCEPTION 'FAIL 6c: negative reading_count accepted.';
    EXCEPTION WHEN check_violation THEN NULL;
    END;
    BEGIN
        UPDATE public.monitoring_sessions SET active_duration_seconds = -1 WHERE id = sid;
        RAISE EXCEPTION 'FAIL 6d: negative active_duration_seconds accepted.';
    EXCEPTION WHEN check_violation THEN NULL;
    END;
    BEGIN
        UPDATE public.monitoring_sessions SET pause_intervals = '{}'::jsonb WHERE id = sid;
        RAISE EXCEPTION 'FAIL 6e: non-array pause_intervals accepted.';
    EXCEPTION WHEN check_violation THEN NULL;
    END;

    -- 7. Old app build compatibility
    -- 7a. Insert with pre-5.0 columns only: defaults apply.
    INSERT INTO public.monitoring_sessions (id, user_id, started_at, ended_at, duration_seconds, movement_count)
    VALUES (legacy_sid, user_a, '2026-01-02T00:00:00Z', '2026-01-02T00:05:00Z', 300, 1);
    SELECT data_source, readings_complete, reading_count
      INTO v_text, v_bool, v_int
      FROM public.monitoring_sessions WHERE id = legacy_sid;
    IF v_text <> 'demo' OR v_bool IS NOT NULL OR v_int IS NOT NULL THEN
        RAISE EXCEPTION 'FAIL 7a: legacy insert got data_source=%, readings_complete=%, reading_count=%.', v_text, v_bool, v_int;
    END IF;
    -- 7b. Old-build re-upsert of a 5.0 session updates only its own columns.
    INSERT INTO public.monitoring_sessions (id, user_id, started_at, ended_at, duration_seconds, movement_count)
    VALUES (sid, user_a, '2026-01-01T00:00:00Z', '2026-01-01T00:10:00Z', 600, 4)
    ON CONFLICT (id) DO UPDATE SET movement_count = EXCLUDED.movement_count;
    SELECT data_source, readings_complete INTO v_text, v_bool
      FROM public.monitoring_sessions WHERE id = sid;
    IF v_text <> 'hardware' OR v_bool IS DISTINCT FROM true THEN
        RAISE EXCEPTION 'FAIL 7b: old-build upsert changed data_source/readings_complete (% / %).', v_text, v_bool;
    END IF;

    -- -------------------------------------------------------------------------
    -- 8. Act as user B: must not see or change user A's data
    -- -------------------------------------------------------------------------
    PERFORM set_config('request.jwt.claims',
        json_build_object('sub', user_b, 'role', 'authenticated')::text, true);
    PERFORM set_config('request.jwt.claim.sub', user_b::text, true);
    IF auth.uid() IS DISTINCT FROM user_b THEN
        RAISE EXCEPTION 'FAIL 8: auth.uid() does not resolve to user B.';
    END IF;

    SELECT count(*) INTO n FROM public.monitoring_sessions WHERE id IN (sid, legacy_sid);
    IF n <> 0 THEN RAISE EXCEPTION 'FAIL 8a: user B can see % of user A''s sessions.', n; END IF;

    SELECT count(*) INTO n FROM public.sensor_readings WHERE session_id = sid;
    IF n <> 0 THEN RAISE EXCEPTION 'FAIL 8b: user B can count % of user A''s readings.', n; END IF;

    v_id := NULL;
    UPDATE public.monitoring_sessions SET readings_complete = false
    WHERE id = sid RETURNING id INTO v_id;
    IF v_id IS NOT NULL THEN RAISE EXCEPTION 'FAIL 8c: user B updated user A''s session.'; END IF;

    DELETE FROM public.sensor_readings WHERE session_id = sid;
    GET DIAGNOSTICS n = ROW_COUNT;
    IF n <> 0 THEN RAISE EXCEPTION 'FAIL 8d: user B deleted % of user A''s readings.', n; END IF;

    BEGIN
        INSERT INTO public.sensor_readings (id, session_id, timestamp)
        VALUES (gen_random_uuid(), sid, now())
        ON CONFLICT (id) DO NOTHING;
        RAISE EXCEPTION 'FAIL 8e: user B inserted a reading into user A''s session.';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;

    BEGIN
        INSERT INTO public.monitoring_sessions (id, user_id, started_at)
        VALUES (sid, user_b, now())
        ON CONFLICT (id) DO UPDATE SET movement_count = 0;
        RAISE EXCEPTION 'FAIL 8f: user B took over user A''s session via upsert.';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;

    BEGIN
        INSERT INTO public.monitoring_sessions (id, user_id, started_at)
        VALUES (foreign_sid, user_a, now());
        RAISE EXCEPTION 'FAIL 8g: user B created a session owned by user A.';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;

    -- -------------------------------------------------------------------------
    -- 9. Back as user A: data unchanged by user B
    -- -------------------------------------------------------------------------
    PERFORM set_config('request.jwt.claims',
        json_build_object('sub', user_a, 'role', 'authenticated')::text, true);
    PERFORM set_config('request.jwt.claim.sub', user_a::text, true);

    SELECT count(*) INTO n FROM public.sensor_readings WHERE session_id = sid;
    SELECT readings_complete INTO v_bool FROM public.monitoring_sessions WHERE id = sid;
    IF n <> 3 OR v_bool IS DISTINCT FROM true THEN
        RAISE EXCEPTION 'FAIL 9: user A data changed (readings=%, readings_complete=%).', n, v_bool;
    END IF;

    -- -------------------------------------------------------------------------
    -- Done: raise on purpose so every change above is rolled back.
    -- -------------------------------------------------------------------------
    RAISE EXCEPTION 'ALL MILESTONE 5.0 STAGING CHECKS PASSED (1-9). This error is intentional: all test changes were rolled back.';
END
$m5$;
