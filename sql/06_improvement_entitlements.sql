-- =====================================================================
-- 06_improvement_entitlements.sql: improvement beyond the brief.
--
-- A booking is accepted only if the member's plan, on the booking date,
-- includes that kind of resource:
--     DESK -> plan feature DESK_ACCESS
--     ROOM -> plan feature MEETING_ROOMS
--
-- Why: the virtual-office membership the Hub is about to launch has no
-- desk. Without this rule nothing stops a cheap virtual-office member from
-- booking desks, giving away the product the physical plans pay for. Because
-- the rule reads the plan's features (data), the manager decides what each
-- plan includes with an INSERT or DELETE on plan_feature, not a code change.
--
-- Run after 02_schema.sql (and 03_seed.sql for the demonstration):
--   docker exec -i hub-postgres psql -U postgres -d hub_coworking -f /sql/06_improvement_entitlements.sql
-- =====================================================================
SET search_path TO hub, public;

CREATE OR REPLACE FUNCTION booking_requires_entitlement() RETURNS trigger
LANGUAGE plpgsql AS
$$
DECLARE
    v_type     text;
    v_feature  text;
    v_plan     text;
BEGIN
    IF NEW.status <> 'CONFIRMED' THEN
        RETURN NEW;                       -- cancelling is always allowed
    END IF;

    SELECT resource_type INTO v_type FROM resource WHERE resource_id = NEW.resource_id;
    v_feature := CASE v_type WHEN 'DESK' THEN 'DESK_ACCESS' WHEN 'ROOM' THEN 'MEETING_ROOMS' END;

    -- The plan held on the booking date. With no membership at all, the
    -- membership check (booking_membership_check) gives the clearer error.
    SELECT p.code INTO v_plan
    FROM   membership ms
    JOIN   plan p ON p.plan_id = ms.plan_id
    WHERE  ms.member_id = NEW.member_id
      AND  NEW.start_at::date BETWEEN ms.start_date AND coalesce(ms.end_date, 'infinity');
    IF v_plan IS NULL THEN
        RETURN NEW;
    END IF;

    IF NOT EXISTS (
        SELECT 1
        FROM   plan p
        JOIN   plan_feature pf ON pf.plan_id = p.plan_id
        JOIN   feature f       ON f.feature_id = pf.feature_id
        WHERE  p.code = v_plan AND f.code = v_feature
    ) THEN
        RAISE EXCEPTION 'Booking refused: plan % does not include % (needed to book a %)',
            v_plan, v_feature, lower(v_type)
            USING ERRCODE = 'check_violation';
    END IF;
    RETURN NEW;
END
$$;

DROP TRIGGER IF EXISTS booking_entitlement_check ON booking;
CREATE TRIGGER booking_entitlement_check BEFORE INSERT OR UPDATE ON booking
    FOR EACH ROW EXECUTE FUNCTION booking_requires_entitlement();

-- ---------------------------------------------------------------------
-- Demonstration: launch a virtual-office plan and try it out. Everything
-- happens in one transaction that is rolled back, so no data is left behind.
-- ---------------------------------------------------------------------
BEGIN;
SELECT FROM set_config('hub.staff_id', (SELECT staff_id FROM staff WHERE role = 'MANAGER')::text, true);

-- The whole launch is rows, not schema changes (price is an example only).
INSERT INTO plan (code, name, description)
VALUES ('VIRTUAL_OFFICE', 'Virtual Office', 'Business address and mail handling, no desk');
INSERT INTO plan_terms (plan_id, monthly_fee, included_room_hours, extra_room_hour_fee, valid_from)
SELECT plan_id, 250, 0, 60, DATE '2025-03-01' FROM plan WHERE code = 'VIRTUAL_OFFICE';
INSERT INTO plan_feature (plan_id, feature_id)
SELECT p.plan_id, f.feature_id
FROM   plan p, feature f
WHERE  p.code = 'VIRTUAL_OFFICE' AND f.code IN ('BUSINESS_ADDRESS', 'MAIL_HANDLING');

INSERT INTO member (first_name, last_name, email, joined_on)
VALUES ('Yaw', 'Boateng', 'yaw@virtual.example', DATE '2025-03-01');
INSERT INTO membership (member_id, plan_id, start_date)
SELECT m.member_id, p.plan_id, DATE '2025-03-01'
FROM   member m, plan p
WHERE  m.email = 'yaw@virtual.example' AND p.code = 'VIRTUAL_OFFICE';

CREATE TEMP TABLE improvement_result (step text, outcome text) ON COMMIT DROP;

DO $$
DECLARE
    v_yaw  int := (SELECT member_id FROM member WHERE email = 'yaw@virtual.example');
    v_naa  int := (SELECT member_id FROM member WHERE email = 'naa.dedei@example.com');
    v_desk int := (SELECT resource_id FROM resource WHERE name = 'Desk 1');
    v_room int := (SELECT resource_id FROM resource WHERE name = 'Room A');

    v_result text;   -- what the database said to each attempt
BEGIN
    -- 1. Virtual-office member books a desk: refused.
    BEGIN
        INSERT INTO booking (member_id, resource_id, start_at, end_at)
        VALUES (v_yaw, v_desk, '2025-03-04 09:00', '2025-03-04 10:00');
        v_result := 'ACCEPTED';
    EXCEPTION WHEN check_violation THEN v_result := 'REFUSED: ' || SQLERRM;
    END;
    INSERT INTO improvement_result VALUES ('Virtual-office member books Desk 1', v_result);

    -- 2. ...and a meeting room: refused, the plan does not include rooms yet.
    BEGIN
        INSERT INTO booking (member_id, resource_id, start_at, end_at)
        VALUES (v_yaw, v_room, '2025-03-04 10:00', '2025-03-04 11:00');
        v_result := 'ACCEPTED';
    EXCEPTION WHEN check_violation THEN v_result := 'REFUSED: ' || SQLERRM;
    END;
    INSERT INTO improvement_result VALUES ('Virtual-office member books Room A', v_result);

    -- 3. The manager decides virtual office includes meeting rooms: one row.
    INSERT INTO plan_feature (plan_id, feature_id)
    SELECT p.plan_id, f.feature_id FROM plan p, feature f
    WHERE  p.code = 'VIRTUAL_OFFICE' AND f.code = 'MEETING_ROOMS';

    BEGIN
        INSERT INTO booking (member_id, resource_id, start_at, end_at)
        VALUES (v_yaw, v_room, '2025-03-04 10:00', '2025-03-04 11:00');
        v_result := 'ACCEPTED';
    EXCEPTION WHEN check_violation THEN v_result := 'REFUSED: ' || SQLERRM;
    END;
    INSERT INTO improvement_result VALUES ('...after adding MEETING_ROOMS to the plan, Room A', v_result);

    -- 4. Existing physical members are unaffected.
    BEGIN
        INSERT INTO booking (member_id, resource_id, start_at, end_at)
        VALUES (v_naa, v_desk, '2025-03-04 09:00', '2025-03-04 10:00');
        v_result := 'ACCEPTED';
    EXCEPTION WHEN check_violation THEN v_result := 'REFUSED: ' || SQLERRM;
    END;
    INSERT INTO improvement_result VALUES ('FLEX member (Naa Dedei) books Desk 1', v_result);
END $$;

SELECT step, outcome FROM improvement_result;
ROLLBACK;
