-- =====================================================================
-- 00_raw_load.sql: load the raw CSV exports into a scratch schema.
--
-- Every column is TEXT on purpose: this is a landing zone that holds the
-- files exactly as given, mistakes included, so they can be inspected with
-- SQL before anything is cleaned into the real schema.
--
-- Run inside the container (the CSVs are mounted at /data):
--   docker exec -i hub-postgres psql -U postgres -d hub_coworking -f /sql/00_raw_load.sql
-- =====================================================================

DROP SCHEMA IF EXISTS raw CASCADE;
CREATE SCHEMA raw;

CREATE TABLE raw.bookings (
    booking_id     text,
    member_name    text,
    company        text,
    member_email   text,
    current_plan   text,
    resource       text,
    resource_type  text,
    hour_starting  text,
    member_notes   text
);

CREATE TABLE raw.invoices (
    invoice_no     text,
    member_email   text,
    month          text,
    amount_ghs     text,
    status         text
);

CREATE TABLE raw.plans (
    plan                 text,
    monthly_fee_ghs      text,
    included_room_hours  text,
    extra_room_hour_ghs  text
);

CREATE TABLE raw.plan_changes (
    member_email  text,
    old_plan      text,
    new_plan      text,
    changed_on    text,
    changed_by    text
);

-- HEADER true skips the first line of each file (the column names).
\copy raw.bookings     FROM '/data/bookings.csv'     WITH (FORMAT csv, HEADER true)
\copy raw.invoices     FROM '/data/invoices.csv'     WITH (FORMAT csv, HEADER true)
\copy raw.plans        FROM '/data/plans.csv'        WITH (FORMAT csv, HEADER true)
\copy raw.plan_changes FROM '/data/plan_changes.csv' WITH (FORMAT csv, HEADER true)

-- Row counts, to check every line arrived.
SELECT 'bookings' AS table_name, count(*) AS row_count FROM raw.bookings
UNION ALL SELECT 'invoices',     count(*) FROM raw.invoices
UNION ALL SELECT 'plans',        count(*) FROM raw.plans
UNION ALL SELECT 'plan_changes', count(*) FROM raw.plan_changes;
