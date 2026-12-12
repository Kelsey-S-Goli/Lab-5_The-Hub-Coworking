-- =====================================================================
-- 03_seed.sql: clean the raw CSV data (schema raw) into the real schema.
-- Each step follows a decision in docs/AmbiguityLog.md (codes in brackets).
--
-- Needs 00_raw_load.sql and 02_schema.sql first. Run:
--   docker exec -i hub-postgres psql -U postgres -d hub_coworking -f /sql/03_seed.sql
-- =====================================================================
\set ON_ERROR_STOP on
SET search_path TO hub, public;

BEGIN;

-- ---------------------------------------------------------------------
-- Staff. The migration account does the load; the manager made the plan
-- changes in the CSV log [P4]. Emails are placeholders for the Hub to replace.
-- ---------------------------------------------------------------------
INSERT INTO staff (full_name, email, role) VALUES
    ('Data Migration', 'migration@thehub.example', 'SYSTEM'),
    ('Hub Manager',    'manager@thehub.example',   'MANAGER');

-- Every write below is recorded as made by the migration account.
SELECT set_config('hub.staff_id',
                  (SELECT staff_id FROM staff WHERE role = 'SYSTEM')::text, true);

-- ---------------------------------------------------------------------
-- Companies: real organisations only, "Freelance" is not one [M1].
-- Green Ghana comes from Efua's email domain, to be confirmed [M3].
-- ---------------------------------------------------------------------
INSERT INTO company (name)
SELECT DISTINCT btrim(company)
FROM   raw.bookings
WHERE  nullif(btrim(company), '') IS NOT NULL
  AND  btrim(company) <> 'Freelance'
UNION
SELECT 'Green Ghana';

-- ---------------------------------------------------------------------
-- Members: one per email, ignoring case [M2]. Where a member appears with
-- and without a company, the row that has one wins (Linda's row 46).
-- ---------------------------------------------------------------------
INSERT INTO member (first_name, last_name, email, company_id, joined_on)
SELECT split_part(b.member_name, ' ', 1),
       nullif(substr(b.member_name, length(split_part(b.member_name, ' ', 1)) + 2), ''),
       lower(b.member_email),
       c.company_id,
       DATE '2025-01-01'                                        -- [M4]
FROM  (SELECT DISTINCT ON (lower(member_email)) *
       FROM   raw.bookings
       ORDER  BY lower(member_email),
                 (nullif(btrim(company), '') IS NULL),          -- rows with a company first
                 booking_id::int) b
LEFT JOIN company c ON c.name = btrim(b.company);

-- Efua only appears in the invoices: name from her email, no last name [M3].
INSERT INTO member (first_name, last_name, email, company_id, joined_on)
SELECT 'Efua', NULL, i.member_email,
       (SELECT company_id FROM company WHERE name = 'Green Ghana'),
       DATE '2025-01-01'
FROM  (SELECT DISTINCT lower(member_email) AS member_email FROM raw.invoices) i
WHERE  NOT EXISTS (SELECT 1 FROM member m WHERE m.email = i.member_email);

-- ---------------------------------------------------------------------
-- Plans, their prices from 2025-01-01 [P2], and their features [P5].
-- ---------------------------------------------------------------------
INSERT INTO plan (code, name, description)
SELECT p.plan, initcap(p.plan), NULL FROM raw.plans p;

INSERT INTO plan_terms (plan_id, monthly_fee, included_room_hours, extra_room_hour_fee, valid_from)
SELECT pl.plan_id, r.monthly_fee_ghs::numeric, r.included_room_hours::int,
       r.extra_room_hour_ghs::numeric, DATE '2025-01-01'
FROM   raw.plans r
JOIN   plan pl ON pl.code = r.plan;

INSERT INTO feature (code, description) VALUES
    ('DESK_ACCESS',      'Can book hot desks'),
    ('MEETING_ROOMS',    'Can book meeting rooms'),
    ('BUSINESS_ADDRESS', 'Use of the Hub as a registered business address'),
    ('MAIL_HANDLING',    'Mail received and handled by the Hub');

-- Today's three physical plans include desks and meeting rooms.
INSERT INTO plan_feature (plan_id, feature_id)
SELECT pl.plan_id, f.feature_id
FROM   plan pl
CROSS JOIN feature f
WHERE  f.code IN ('DESK_ACCESS', 'MEETING_ROOMS');

-- ---------------------------------------------------------------------
-- Memberships: rebuild each member's plan history [P1, M4, M5].
-- ---------------------------------------------------------------------
-- Members who changed plan: the old plan up to the day before the change...
INSERT INTO membership (member_id, plan_id, start_date, end_date, created_by_staff_id)
SELECT m.member_id, p.plan_id, DATE '2025-01-01', pc.changed_on::date - 1,
       (SELECT staff_id FROM staff WHERE role = 'MANAGER')
FROM   raw.plan_changes pc
JOIN   member m ON m.email = lower(pc.member_email)
JOIN   plan   p ON p.code  = pc.old_plan;

-- ...and the new plan from the change date onwards.
INSERT INTO membership (member_id, plan_id, start_date, end_date, created_by_staff_id)
SELECT m.member_id, p.plan_id, pc.changed_on::date, NULL,
       (SELECT staff_id FROM staff WHERE role = 'MANAGER')
FROM   raw.plan_changes pc
JOIN   member m ON m.email = lower(pc.member_email)
JOIN   plan   p ON p.code  = pc.new_plan;

-- Everyone else has held their current plan since 2025-01-01.
INSERT INTO membership (member_id, plan_id, start_date, end_date)
SELECT DISTINCT m.member_id, p.plan_id, DATE '2025-01-01', NULL::date
FROM   raw.bookings b
JOIN   member m ON m.email = lower(b.member_email)
JOIN   plan   p ON p.code  = b.current_plan
WHERE  NOT EXISTS (SELECT 1 FROM membership x WHERE x.member_id = m.member_id);

-- A member with no bookings (Efua): the plan whose fee matches her
-- January invoice [M3].
INSERT INTO membership (member_id, plan_id, start_date, end_date)
SELECT m.member_id, pt.plan_id, DATE '2025-01-01', NULL::date
FROM   member m
JOIN   raw.invoices i ON lower(i.member_email) = m.email AND i.month = '2025-01'
JOIN   plan_terms pt  ON pt.monthly_fee = i.amount_ghs::numeric
WHERE  NOT EXISTS (SELECT 1 FROM membership x WHERE x.member_id = m.member_id);

-- ---------------------------------------------------------------------
-- Resources: the rooms and desks seen in the bookings.
-- ---------------------------------------------------------------------
INSERT INTO resource (name, resource_type)
SELECT DISTINCT resource, resource_type FROM raw.bookings ORDER BY resource;

-- ---------------------------------------------------------------------
-- Bookings: one 1-hour booking per CSV row [B1], keeping the CSV
-- booking_id so a disputed booking can be traced back to the export.
-- The double-booked slot keeps only its first booking [B2]: #45 is left
-- out and listed by the query at the end of this script.
-- ---------------------------------------------------------------------
INSERT INTO booking (booking_id, member_id, resource_id, start_at, end_at, status)
OVERRIDING SYSTEM VALUE
SELECT b.booking_id::int, m.member_id, r.resource_id,
       b.hour_starting::timestamp AT TIME ZONE 'Africa/Accra',
       b.hour_starting::timestamp AT TIME ZONE 'Africa/Accra' + interval '1 hour',
       'CONFIRMED'
FROM   raw.bookings b
JOIN   member   m ON m.email = lower(b.member_email)
JOIN   resource r ON r.name  = b.resource
WHERE  b.booking_id::int = (SELECT min(x.booking_id::int)
                            FROM   raw.bookings x
                            WHERE  x.resource = b.resource
                              AND  x.hour_starting::timestamp = b.hour_starting::timestamp)
ORDER  BY b.booking_id::int;

-- New bookings continue numbering after the imported ones.
SELECT setval(pg_get_serial_sequence('hub.booking', 'booking_id'),
              (SELECT max(booking_id) FROM booking));

-- ---------------------------------------------------------------------
-- Invoices: raised on the last day of the month, under the membership
-- active that day [I1]; due 14 days later (assumed: no due dates given).
-- ---------------------------------------------------------------------
INSERT INTO invoice (invoice_number, membership_id, period_start, period_end,
                     issued_on, due_on, status)
SELECT i.invoice_no,
       ms.membership_id,
       p.period_start,
       p.period_end,
       p.period_end,
       p.period_end + 14,
       i.status
FROM   raw.invoices i
CROSS JOIN LATERAL (
       SELECT (i.month || '-01')::date                                       AS period_start,
              ((i.month || '-01')::date + interval '1 month - 1 day')::date AS period_end
       ) p
JOIN   member m      ON m.email = lower(i.member_email)
JOIN   membership ms ON ms.member_id = m.member_id
                    AND p.period_end BETWEEN ms.start_date AND coalesce(ms.end_date, 'infinity');

-- One membership-fee line per invoice, at the price valid on the issue date [I2].
INSERT INTO invoice_line (invoice_id, line_no, line_type, description, quantity, unit_price)
SELECT inv.invoice_id, 1, 'MEMBERSHIP_FEE',
       pl.name || ' membership, ' || to_char(inv.period_start, 'FMMonth YYYY'),
       1, pt.monthly_fee
FROM   invoice inv
JOIN   membership ms ON ms.membership_id = inv.membership_id
JOIN   plan pl       ON pl.plan_id = ms.plan_id
JOIN   plan_terms pt ON pt.plan_id = ms.plan_id
                    AND inv.issued_on BETWEEN pt.valid_from AND coalesce(pt.valid_to, 'infinity');

-- Safety net: every rebuilt invoice must total exactly what the CSV says.
DO $$
DECLARE v_bad int;
BEGIN
    SELECT count(*) INTO v_bad
    FROM   raw.invoices r
    LEFT JOIN invoice i        ON i.invoice_number = r.invoice_no
    LEFT JOIN invoice_total t  ON t.invoice_id     = i.invoice_id
    WHERE  t.total_amount IS DISTINCT FROM r.amount_ghs::numeric;
    IF v_bad > 0 THEN
        RAISE EXCEPTION '% invoice(s) do not match invoices.csv', v_bad;
    END IF;
END $$;

COMMIT;

-- ---------------------------------------------------------------------
-- Load report
-- ---------------------------------------------------------------------
SELECT 'staff' AS table_name, count(*) AS row_count FROM staff
UNION ALL SELECT 'company',      count(*) FROM company
UNION ALL SELECT 'member',       count(*) FROM member
UNION ALL SELECT 'plan',         count(*) FROM plan
UNION ALL SELECT 'plan_terms',   count(*) FROM plan_terms
UNION ALL SELECT 'feature',      count(*) FROM feature
UNION ALL SELECT 'membership',   count(*) FROM membership
UNION ALL SELECT 'resource',     count(*) FROM resource
UNION ALL SELECT 'booking',      count(*) FROM booking
UNION ALL SELECT 'invoice',      count(*) FROM invoice
UNION ALL SELECT 'invoice_line', count(*) FROM invoice_line
UNION ALL SELECT 'audit_log',    count(*) FROM audit_log;

-- Raw bookings left out of the clean data, and why [B2].
SELECT b.booking_id::int AS raw_booking_id, b.member_name, b.resource, b.hour_starting,
       'double booking: slot already held by booking ' ||
       (SELECT min(x.booking_id::int) FROM raw.bookings x
        WHERE x.resource = b.resource AND x.hour_starting = b.hour_starting) AS reason
FROM   raw.bookings b
WHERE  NOT EXISTS (SELECT 1 FROM booking k WHERE k.booking_id = b.booking_id::int);
