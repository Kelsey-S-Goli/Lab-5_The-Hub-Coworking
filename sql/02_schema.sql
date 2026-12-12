-- =====================================================================
-- 02_schema.sql: physical schema for The Hub Coworking (PostgreSQL 18).
--
-- Third normal form. Every business rule that "must never happen" is a
-- constraint or trigger here, so no application can break it.
--
-- Run:
--   docker exec -i hub-postgres psql -U postgres -d hub_coworking -f /sql/02_schema.sql
--
-- Who made a change: every connection must say which staff member it acts
-- for, before writing:   SELECT set_config('hub.staff_id', '<staff_id>', false);
-- Columns such as created_by_staff_id default to it, and the audit trigger
-- records it. A write without it is refused.
-- =====================================================================

DROP SCHEMA IF EXISTS hub CASCADE;
CREATE SCHEMA hub;
SET search_path TO hub, public;

-- btree_gist lets an exclusion constraint mix "=" (same room) with "&&"
-- (overlapping time). citext gives case-insensitive text for emails.
CREATE EXTENSION IF NOT EXISTS btree_gist SCHEMA public;
CREATE EXTENSION IF NOT EXISTS citext     SCHEMA public;

-- The Hub runs in Accra (UTC+0). Dates and "whole hour" checks use this zone.
ALTER DATABASE hub_coworking SET timezone TO 'Africa/Accra';
SET timezone TO 'Africa/Accra';

-- Helper: the staff member this session acts for, or NULL if not set.
CREATE FUNCTION current_staff_id() RETURNS int
LANGUAGE sql STABLE AS
$$ SELECT nullif(current_setting('hub.staff_id', true), '')::int $$;

-- ---------------------------------------------------------------------
-- People
-- ---------------------------------------------------------------------
CREATE TABLE staff (
    staff_id   int GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    full_name  text   NOT NULL,
    email      citext NOT NULL UNIQUE,
    role       text   NOT NULL CHECK (role IN ('MANAGER', 'FRONT_DESK', 'SYSTEM')),
    is_active  boolean NOT NULL DEFAULT true
);

CREATE TABLE company (
    company_id  int GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    name        text NOT NULL UNIQUE CHECK (btrim(name) <> ''),
    created_at  timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE member (
    member_id   int GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    first_name  text   NOT NULL CHECK (btrim(first_name) <> ''),
    last_name   text,                                   -- unknown for some (log M3)
    email       citext NOT NULL UNIQUE                  -- R5: LINDA@ = linda@
                CHECK (email ~ '^[^@\s]+@[^@\s]+\.[^@\s]+$'),
    phone       text,
    -- A company that still has members cannot be deleted (RESTRICT):
    -- removing it would silently turn its members into freelancers.
    company_id  int REFERENCES company ON DELETE RESTRICT,
    joined_on   date NOT NULL DEFAULT current_date,
    status      text NOT NULL DEFAULT 'ACTIVE'
                CHECK (status IN ('ACTIVE', 'SUSPENDED', 'LEFT'))
);

-- ---------------------------------------------------------------------
-- Plans, their prices over time, and what they include
-- ---------------------------------------------------------------------
CREATE TABLE plan (
    plan_id      int GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    code         text NOT NULL UNIQUE CHECK (code ~ '^[A-Z_]+$'),
    name         text NOT NULL,
    description  text,
    is_active    boolean NOT NULL DEFAULT true          -- retired plans stay for history
);

-- One row per price version. valid_to is inclusive; NULL = still current.
CREATE TABLE plan_terms (
    plan_terms_id        int GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    -- Prices are history: a plan with price versions cannot be deleted.
    plan_id              int NOT NULL REFERENCES plan ON DELETE RESTRICT,
    monthly_fee          numeric(10,2) NOT NULL CHECK (monthly_fee >= 0),
    included_room_hours  int           NOT NULL CHECK (included_room_hours >= 0),
    extra_room_hour_fee  numeric(10,2) NOT NULL CHECK (extra_room_hour_fee >= 0),
    valid_from           date NOT NULL,
    valid_to             date CHECK (valid_to >= valid_from),
    set_by_staff_id      int  NOT NULL DEFAULT current_staff_id() REFERENCES staff ON DELETE RESTRICT,
    set_at               timestamptz NOT NULL DEFAULT now(),
    -- R4: a plan never has two prices on the same day.
    CONSTRAINT plan_terms_no_overlap EXCLUDE USING gist (
        plan_id WITH =,
        daterange(valid_from, valid_to, '[]') WITH &&
    )
);

CREATE TABLE feature (
    feature_id   int GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    code         text NOT NULL UNIQUE CHECK (code ~ '^[A-Z_]+$'),
    description  text NOT NULL
);

CREATE TABLE plan_feature (
    -- The link only means something while both sides exist: deleting a
    -- plan removes its feature list (CASCADE); a feature still offered by
    -- a plan cannot be deleted (RESTRICT).
    plan_id     int NOT NULL REFERENCES plan    ON DELETE CASCADE,
    feature_id  int NOT NULL REFERENCES feature ON DELETE RESTRICT,
    PRIMARY KEY (plan_id, feature_id)
);

-- ---------------------------------------------------------------------
-- Memberships: which plan a member held, and when (end_date inclusive)
-- ---------------------------------------------------------------------
CREATE TABLE membership (
    membership_id        int GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    member_id            int  NOT NULL REFERENCES member ON DELETE RESTRICT,
    plan_id              int  NOT NULL REFERENCES plan   ON DELETE RESTRICT,
    start_date           date NOT NULL,
    end_date             date CHECK (end_date >= start_date),
    created_by_staff_id  int  NOT NULL DEFAULT current_staff_id() REFERENCES staff ON DELETE RESTRICT,
    created_at           timestamptz NOT NULL DEFAULT now(),
    -- R3: one plan per member on any given day.
    CONSTRAINT membership_no_overlap EXCLUDE USING gist (
        member_id WITH =,
        daterange(start_date, end_date, '[]') WITH &&
    )
);

-- ---------------------------------------------------------------------
-- Rooms and desks, and their bookings
-- ---------------------------------------------------------------------
CREATE TABLE resource (
    resource_id    int GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    name           text NOT NULL UNIQUE,
    resource_type  text NOT NULL CHECK (resource_type IN ('ROOM', 'DESK')),
    capacity       int  CHECK (capacity > 0),
    is_active      boolean NOT NULL DEFAULT true
);

CREATE TABLE booking (
    booking_id           int GENERATED BY DEFAULT AS IDENTITY PRIMARY KEY,
    -- A member or resource with booking history cannot be deleted.
    member_id            int NOT NULL REFERENCES member   ON DELETE RESTRICT,
    resource_id          int NOT NULL REFERENCES resource ON DELETE RESTRICT,
    start_at             timestamptz NOT NULL,
    end_at               timestamptz NOT NULL,
    status               text NOT NULL DEFAULT 'CONFIRMED'
                         CHECK (status IN ('CONFIRMED', 'CANCELLED')),
    created_by_staff_id  int NOT NULL DEFAULT current_staff_id() REFERENCES staff ON DELETE RESTRICT,
    created_at           timestamptz NOT NULL DEFAULT now(),
    -- R2: bookings are whole hours, and end after they start.
    CONSTRAINT booking_end_after_start CHECK (end_at > start_at),
    CONSTRAINT booking_whole_hours CHECK (
        start_at = date_trunc('hour', start_at) AND end_at = date_trunc('hour', end_at)
    ),
    -- R1, THE rule: a room or desk is never booked twice for the same time.
    -- Any two confirmed bookings of the same resource whose time ranges
    -- overlap are refused. Cancelled bookings free the slot (log B3).
    CONSTRAINT booking_no_double_booking EXCLUDE USING gist (
        resource_id WITH =,
        tstzrange(start_at, end_at, '[)') WITH &&
    ) WHERE (status = 'CONFIRMED')
);
CREATE INDEX booking_member_idx ON booking (member_id, start_at);

-- ---------------------------------------------------------------------
-- Invoices
-- ---------------------------------------------------------------------
CREATE TABLE invoice (
    invoice_id          int GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    invoice_number      text NOT NULL UNIQUE,
    -- The exact plan the member was on when it was raised (log I1).
    -- Invoices are legal records: their membership cannot be deleted.
    membership_id       int  NOT NULL REFERENCES membership ON DELETE RESTRICT,
    period_start        date NOT NULL,
    period_end          date NOT NULL,
    issued_on           date NOT NULL,
    due_on              date NOT NULL,
    status              text NOT NULL DEFAULT 'ISSUED'
                        CHECK (status IN ('DRAFT', 'ISSUED', 'PAID', 'VOID')),
    issued_by_staff_id  int  NOT NULL DEFAULT current_staff_id() REFERENCES staff ON DELETE RESTRICT,
    CONSTRAINT invoice_period_valid CHECK (period_end >= period_start),
    CONSTRAINT invoice_due_after_issue CHECK (due_on >= issued_on)
);
-- One live invoice per membership per billing period (a VOID one can be re-issued).
CREATE UNIQUE INDEX invoice_one_per_period
    ON invoice (membership_id, period_start) WHERE status <> 'VOID';

CREATE TABLE invoice_line (
    invoice_line_id  int GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    -- Lines are part of their invoice and mean nothing without it.
    invoice_id       int  NOT NULL REFERENCES invoice ON DELETE CASCADE,
    line_no          int  NOT NULL CHECK (line_no > 0),
    line_type        text NOT NULL
                     CHECK (line_type IN ('MEMBERSHIP_FEE', 'EXTRA_ROOM_HOURS', 'ADJUSTMENT')),
    description      text NOT NULL,
    quantity         numeric(10,2) NOT NULL CHECK (quantity > 0),
    -- The price charged at the time, frozen. Only adjustments may be negative.
    unit_price       numeric(10,2) NOT NULL
                     CHECK (unit_price >= 0 OR line_type = 'ADJUSTMENT'),
    UNIQUE (invoice_id, line_no)
);

-- R6: the total is derived, never stored.
CREATE VIEW invoice_total AS
SELECT i.invoice_id,
       coalesce(sum(l.quantity * l.unit_price), 0)::numeric(12,2) AS total_amount
FROM   invoice i
LEFT JOIN invoice_line l USING (invoice_id)
GROUP  BY i.invoice_id;

-- ---------------------------------------------------------------------
-- Audit log: who changed what, and when (append-only)
-- ---------------------------------------------------------------------
CREATE TABLE audit_log (
    audit_id             bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    table_name           text  NOT NULL,
    row_pk               text  NOT NULL,
    action               text  NOT NULL CHECK (action IN ('INSERT', 'UPDATE', 'DELETE')),
    old_values           jsonb,
    new_values           jsonb,
    changed_by_staff_id  int   NOT NULL REFERENCES staff ON DELETE RESTRICT,
    changed_at           timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX audit_log_row_idx ON audit_log (table_name, row_pk, changed_at);

-- ---------------------------------------------------------------------
-- Triggers
-- ---------------------------------------------------------------------

-- Writes one audit row per changed row. TG_ARGV[0] is the PK column name.
CREATE FUNCTION audit_row_change() RETURNS trigger
LANGUAGE plpgsql AS
$$
DECLARE
    v_staff int := current_staff_id();
    v_row   jsonb := CASE WHEN TG_OP = 'DELETE' THEN to_jsonb(OLD) ELSE to_jsonb(NEW) END;
BEGIN
    IF v_staff IS NULL THEN
        RAISE EXCEPTION 'Change to % refused: no staff member set for this session', TG_TABLE_NAME
            USING HINT = 'Run: SELECT set_config(''hub.staff_id'', ''<staff_id>'', false);';
    END IF;
    -- An update that changes nothing is not worth logging.
    IF TG_OP = 'UPDATE' AND to_jsonb(OLD) = to_jsonb(NEW) THEN
        RETURN NEW;
    END IF;
    INSERT INTO audit_log (table_name, row_pk, action, old_values, new_values, changed_by_staff_id)
    VALUES (TG_TABLE_NAME,
            v_row ->> TG_ARGV[0],
            TG_OP,
            CASE WHEN TG_OP <> 'INSERT' THEN to_jsonb(OLD) END,
            CASE WHEN TG_OP <> 'DELETE' THEN to_jsonb(NEW) END,
            v_staff);
    RETURN NULL;   -- AFTER trigger: return value is ignored
END
$$;

CREATE TRIGGER booking_audit      AFTER INSERT OR UPDATE OR DELETE ON booking
    FOR EACH ROW EXECUTE FUNCTION audit_row_change('booking_id');
CREATE TRIGGER plan_terms_audit   AFTER INSERT OR UPDATE OR DELETE ON plan_terms
    FOR EACH ROW EXECUTE FUNCTION audit_row_change('plan_terms_id');
CREATE TRIGGER membership_audit   AFTER INSERT OR UPDATE OR DELETE ON membership
    FOR EACH ROW EXECUTE FUNCTION audit_row_change('membership_id');
CREATE TRIGGER invoice_audit      AFTER INSERT OR UPDATE OR DELETE ON invoice
    FOR EACH ROW EXECUTE FUNCTION audit_row_change('invoice_id');
CREATE TRIGGER invoice_line_audit AFTER INSERT OR UPDATE OR DELETE ON invoice_line
    FOR EACH ROW EXECUTE FUNCTION audit_row_change('invoice_line_id');

-- The audit log itself can never be edited or deleted.
CREATE FUNCTION audit_log_is_append_only() RETURNS trigger
LANGUAGE plpgsql AS
$$
BEGIN
    RAISE EXCEPTION 'audit_log is append-only: % is not allowed', TG_OP;
END
$$;
CREATE TRIGGER audit_log_no_change BEFORE UPDATE OR DELETE ON audit_log
    FOR EACH ROW EXECUTE FUNCTION audit_log_is_append_only();

-- Log B4: a booking needs a membership active on the booking's date.
CREATE FUNCTION booking_requires_membership() RETURNS trigger
LANGUAGE plpgsql AS
$$
BEGIN
    IF NEW.status = 'CONFIRMED' AND NOT EXISTS (
        SELECT 1 FROM membership m
        WHERE  m.member_id = NEW.member_id
          AND  NEW.start_at::date BETWEEN m.start_date AND coalesce(m.end_date, 'infinity')
    ) THEN
        RAISE EXCEPTION 'Booking refused: member % has no active membership on %',
            NEW.member_id, NEW.start_at::date
            USING ERRCODE = 'check_violation';
    END IF;
    RETURN NEW;
END
$$;
CREATE TRIGGER booking_membership_check BEFORE INSERT OR UPDATE ON booking
    FOR EACH ROW EXECUTE FUNCTION booking_requires_membership();

-- Log I1: an invoice is raised under the membership active on the last
-- day of its billing period, and that membership belongs to the member.
CREATE FUNCTION invoice_membership_covers_period() RETURNS trigger
LANGUAGE plpgsql AS
$$
BEGIN
    IF NOT EXISTS (
        SELECT 1 FROM membership m
        WHERE  m.membership_id = NEW.membership_id
          AND  NEW.period_end BETWEEN m.start_date AND coalesce(m.end_date, 'infinity')
    ) THEN
        RAISE EXCEPTION 'Invoice % refused: membership % is not active on %',
            NEW.invoice_number, NEW.membership_id, NEW.period_end
            USING ERRCODE = 'check_violation';
    END IF;
    RETURN NEW;
END
$$;
CREATE TRIGGER invoice_membership_check BEFORE INSERT OR UPDATE ON invoice
    FOR EACH ROW EXECUTE FUNCTION invoice_membership_covers_period();
