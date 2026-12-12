-- =====================================================================
-- 04_constraint_tests.sql: try to break each business rule and show the
-- database refuses. Every attempt runs inside its own sub-transaction and
-- is undone, so the data is unchanged afterwards.
--
-- Run after 03_seed.sql:
--   docker exec -i hub-postgres psql -U postgres -d hub_coworking -f /sql/04_constraint_tests.sql
-- Each line of output reads PASS (refused as expected) or FAIL; the script
-- exits with an error if any test fails.
-- =====================================================================
SET search_path TO hub, public;
SELECT FROM set_config('hub.staff_id', (SELECT staff_id FROM staff WHERE role = 'MANAGER')::text, false);

CREATE TEMP TABLE test_result (test text, outcome text);

-- Runs one statement that should be refused; records PASS or FAIL.
--
-- How the undo works: if the statement is (wrongly) accepted, we raise our
-- own error with the made-up SQLSTATE 'ZZ001' to roll the change back. A
-- private code is needed because the schema's triggers raise the generic
-- code P0001 for real refusals, and those must be counted as PASS. The
-- outcome is kept in a variable, not a table row, because the rollback
-- would undo a row written inside the block.
CREATE FUNCTION pg_temp.expect_refusal(p_test text, p_sql text) RETURNS void
LANGUAGE plpgsql AS
$$
DECLARE
    v_outcome text;   -- variables survive the sub-transaction rollback; table rows would not
BEGIN
    BEGIN
        EXECUTE p_sql;
        v_outcome := 'FAIL: the database accepted it';
        RAISE EXCEPTION 'undo' USING ERRCODE = 'ZZ001';      -- our own code: undo the change
    EXCEPTION
        WHEN SQLSTATE 'ZZ001' THEN NULL;
        WHEN OTHERS THEN v_outcome := 'PASS: ' || SQLERRM;
    END;
    INSERT INTO test_result VALUES (p_test, v_outcome);
END
$$;

-- R1: re-insert raw booking #45, the double booking from the CSV.
SELECT FROM pg_temp.expect_refusal('R1 double booking (raw #45, Room A 2025-02-20 11:00)', $q$
    INSERT INTO booking (member_id, resource_id, start_at, end_at)
    SELECT (SELECT member_id FROM member WHERE email = 'zainab@sahelfoods.com'),
           (SELECT resource_id FROM resource WHERE name = 'Room A'),
           '2025-02-20 11:00', '2025-02-20 12:00' $q$);

-- R1: a longer booking that only partly overlaps an existing one.
SELECT FROM pg_temp.expect_refusal('R1 partial overlap (Room A 10:00-12:00 on 2025-02-20)', $q$
    INSERT INTO booking (member_id, resource_id, start_at, end_at)
    SELECT (SELECT member_id FROM member WHERE email = 'kojo.anane@example.com'),
           (SELECT resource_id FROM resource WHERE name = 'Room A'),
           '2025-02-20 10:00', '2025-02-20 12:00' $q$);

-- R1 also covers desks: move booking 6 onto the hour of booking 3 (Desk 1).
SELECT FROM pg_temp.expect_refusal('R1 desk double booking by UPDATE', $q$
    UPDATE booking SET start_at = '2025-02-04 13:00', end_at = '2025-02-04 14:00'
    WHERE  booking_id = 6 $q$);

-- R2: bookings must be whole hours.
SELECT FROM pg_temp.expect_refusal('R2 booking not on a whole hour (09:30)', $q$
    INSERT INTO booking (member_id, resource_id, start_at, end_at)
    VALUES (1, 1, '2025-03-03 09:30', '2025-03-03 10:30') $q$);

SELECT FROM pg_temp.expect_refusal('R2 booking ending before it starts', $q$
    INSERT INTO booking (member_id, resource_id, start_at, end_at)
    VALUES (1, 1, '2025-03-03 11:00', '2025-03-03 10:00') $q$);

-- R3: a member cannot hold two plans on the same day.
SELECT FROM pg_temp.expect_refusal('R3 overlapping membership', $q$
    INSERT INTO membership (member_id, plan_id, start_date)
    VALUES ((SELECT member_id FROM member WHERE email = 'kojo.anane@example.com'),
            (SELECT plan_id FROM plan WHERE code = 'STUDIO'), '2025-02-15') $q$);

-- R4: a plan cannot have two prices on the same day.
SELECT FROM pg_temp.expect_refusal('R4 overlapping price version', $q$
    INSERT INTO plan_terms (plan_id, monthly_fee, included_room_hours, extra_room_hour_fee, valid_from)
    VALUES ((SELECT plan_id FROM plan WHERE code = 'FLEX'), 350, 4, 60, '2025-02-01') $q$);

-- R5: emails are unique regardless of case (Linda's two spellings).
SELECT FROM pg_temp.expect_refusal('R5 duplicate email in different case', $q$
    INSERT INTO member (first_name, last_name, email)
    VALUES ('Linda', 'Owusu', 'LINDA@owusuco.com') $q$);

-- B4: a booking needs an active membership on its date.
SELECT FROM pg_temp.expect_refusal('B4 booking before membership starts (2024-12-02)', $q$
    INSERT INTO booking (member_id, resource_id, start_at, end_at)
    VALUES (1, 1, '2024-12-02 09:00', '2024-12-02 10:00') $q$);

-- I1: an invoice must use the membership active at the end of its period.
SELECT FROM pg_temp.expect_refusal('I1 invoice under a membership that had ended', $q$
    INSERT INTO invoice (invoice_number, membership_id, period_start, period_end, issued_on, due_on)
    SELECT 'INV-TEST', ms.membership_id, '2025-02-01', '2025-02-28', '2025-02-28', '2025-03-14'
    FROM   membership ms JOIN member m USING (member_id)
    WHERE  m.email = 'zainab@sahelfoods.com' AND ms.end_date IS NOT NULL $q$);

-- History: a member with bookings and invoices cannot be deleted [M5].
SELECT FROM pg_temp.expect_refusal('M5 delete a member with history', $q$
    DELETE FROM member WHERE email = 'nii@armahdigital.com' $q$);

-- Audit: the log cannot be rewritten.
SELECT FROM pg_temp.expect_refusal('Audit log cannot be edited', $q$
    UPDATE audit_log SET changed_by_staff_id = 2 $q$);

-- Audit: a change without a named staff member is refused.
SELECT FROM pg_temp.expect_refusal('Audit: change with no staff member set', $q$
    DO $d$ BEGIN
        PERFORM set_config('hub.staff_id', '', true);
        UPDATE booking SET status = 'CANCELLED' WHERE booking_id = 1;
    END $d$ $q$);

-- Positive check: a cancelled booking frees its slot (log B3).
DO $$
DECLARE
    v_outcome text;
BEGIN
    BEGIN
        UPDATE booking SET status = 'CANCELLED' WHERE booking_id = 44;
        INSERT INTO booking (member_id, resource_id, start_at, end_at)
        SELECT (SELECT member_id FROM member WHERE email = 'zainab@sahelfoods.com'),
               (SELECT resource_id FROM resource WHERE name = 'Room A'),
               '2025-02-20 11:00', '2025-02-20 12:00';
        v_outcome := 'PASS: rebooking accepted';
        RAISE EXCEPTION 'undo' USING ERRCODE = 'ZZ001';
    EXCEPTION
        WHEN SQLSTATE 'ZZ001' THEN NULL;
        WHEN OTHERS THEN v_outcome := 'FAIL: ' || SQLERRM;
    END;
    INSERT INTO test_result VALUES ('B3 cancelled booking frees the slot', v_outcome);
END $$;

SELECT test, outcome FROM test_result;

-- Make the run itself fail (non-zero exit with ON_ERROR_STOP) if any test
-- did not pass, so a broken rule cannot go unnoticed in a long output.
DO $$
DECLARE
    v_failed text;
BEGIN
    SELECT string_agg(test, '; ') INTO v_failed
    FROM   test_result
    WHERE  outcome NOT LIKE 'PASS%';
    IF v_failed IS NOT NULL THEN
        RAISE EXCEPTION 'Constraint tests failed: %', v_failed;
    END IF;
    RAISE NOTICE 'All % constraint tests passed', (SELECT count(*) FROM test_result);
END $$;
