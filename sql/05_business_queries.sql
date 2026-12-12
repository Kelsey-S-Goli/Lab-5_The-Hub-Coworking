-- =====================================================================
-- 05_business_queries.sql: answers to BUSINESS_QUESTIONS.md.
-- "Today" is 2025-02-28; "last month" is February 2025.
--
-- Run after 03_seed.sql:
--   docker exec -i hub-postgres psql -U postgres -d hub_coworking -f /sql/05_business_queries.sql
-- =====================================================================
SET search_path TO hub, public;
SET timezone TO 'Africa/Accra';

-- ---------------------------------------------------------------------
-- Q1. How well is each room used?
-- Booked hours in February as a share of available hours (weekdays,
-- 09:00-17:00), for every room, including rooms nobody booked.
-- ---------------------------------------------------------------------
-- Builds every open hour of February (20 weekdays x 8 = 160 slots), pairs it
-- with every room, and LEFT JOINs confirmed bookings covering that slot, so a
-- room with no bookings still appears with 0 hours.
WITH open_slot AS (
    SELECT slot AS slot_start
    FROM   generate_series(TIMESTAMPTZ '2025-02-01 00:00',
                           TIMESTAMPTZ '2025-02-28 23:00',
                           interval '1 hour') AS slot
    WHERE  extract(isodow FROM slot) BETWEEN 1 AND 5          -- Monday-Friday
      AND  slot::time >= TIME '09:00' AND slot::time < TIME '17:00'
)
SELECT r.name                                              AS room,
       count(b.booking_id)                                 AS hours_booked,
       count(*)                                            AS hours_available,
       round(100.0 * count(b.booking_id) / count(*), 1)    AS utilisation_pct
FROM   resource r
CROSS JOIN open_slot s
LEFT JOIN booking b
       ON  b.resource_id = r.resource_id
       AND b.status      = 'CONFIRMED'
       AND s.slot_start >= b.start_at
       AND s.slot_start <  b.end_at
WHERE  r.resource_type = 'ROOM'
GROUP  BY r.resource_id, r.name
ORDER  BY utilisation_pct DESC, room;

-- ---------------------------------------------------------------------
-- Q2. How much revenue does each member bring?
-- Invoiced amounts per member for January and February (void invoices excluded).
-- ---------------------------------------------------------------------
-- Sums each member's invoice totals per month through their memberships;
-- LEFT JOINs keep members who were never invoiced, at 0.
SELECT m.first_name || coalesce(' ' || m.last_name, '')            AS member,
       coalesce(sum(t.total_amount) FILTER (WHERE i.period_start = DATE '2025-01-01'), 0) AS january_ghs,
       coalesce(sum(t.total_amount) FILTER (WHERE i.period_start = DATE '2025-02-01'), 0) AS february_ghs,
       coalesce(sum(t.total_amount), 0)                                                    AS total_ghs
FROM   member m
LEFT JOIN membership ms   ON ms.member_id = m.member_id
LEFT JOIN invoice i       ON i.membership_id = ms.membership_id
                         AND i.status <> 'VOID'
                         AND i.period_start BETWEEN DATE '2025-01-01' AND DATE '2025-02-01'
LEFT JOIN invoice_total t ON t.invoice_id = i.invoice_id
GROUP  BY m.member_id, member
ORDER  BY total_ghs DESC, member;

-- ---------------------------------------------------------------------
-- Q3. Which members are barely using what they pay for?
-- Members who booked fewer room hours in February than their plan includes.
-- (Must include members with no bookings at all.)
-- ---------------------------------------------------------------------
-- Takes each member's plan on 2025-02-28 and its included room hours, LEFT
-- JOINs their February room bookings (so zero bookings count as 0 hours),
-- and keeps those below their allowance. Desk hours do not count [log P3].
SELECT m.first_name || coalesce(' ' || m.last_name, '')  AS member,
       p.code                                            AS plan,
       pt.included_room_hours,
       coalesce(sum(extract(epoch FROM b.end_at - b.start_at) / 3600), 0)::int AS room_hours_booked,
       pt.included_room_hours
         - coalesce(sum(extract(epoch FROM b.end_at - b.start_at) / 3600), 0)::int AS unused_hours
FROM   member m
JOIN   membership ms ON ms.member_id = m.member_id
                    AND DATE '2025-02-28' BETWEEN ms.start_date AND coalesce(ms.end_date, 'infinity')
JOIN   plan p        ON p.plan_id = ms.plan_id
JOIN   plan_terms pt ON pt.plan_id = ms.plan_id
                    AND DATE '2025-02-28' BETWEEN pt.valid_from AND coalesce(pt.valid_to, 'infinity')
LEFT JOIN (booking b JOIN resource r ON r.resource_id = b.resource_id AND r.resource_type = 'ROOM')
       ON  b.member_id = m.member_id
       AND b.status    = 'CONFIRMED'
       AND b.start_at >= TIMESTAMPTZ '2025-02-01'
       AND b.start_at <  TIMESTAMPTZ '2025-03-01'
GROUP  BY m.member_id, member, p.code, pt.included_room_hours
HAVING coalesce(sum(extract(epoch FROM b.end_at - b.start_at) / 3600), 0) < pt.included_room_hours
ORDER  BY unused_hours DESC, member;

-- ---------------------------------------------------------------------
-- Q4. Reconstruct an invoice, for a dispute.
-- Zainab Musah's January invoice: the plan she was on when it was raised,
-- and why the amount differs from February's.
-- ---------------------------------------------------------------------
-- 4a. The January invoice line by line: header, the plan it was raised
-- under (via its membership), the price version used, and each line.
SELECT i.invoice_number,
       i.period_start, i.period_end, i.issued_on, i.status,
       p.code                         AS plan_when_raised,
       ms.start_date                  AS plan_held_from,
       ms.end_date                    AS plan_held_until,
       l.line_no, l.line_type, l.description,
       l.quantity, l.unit_price,
       (l.quantity * l.unit_price)::numeric(12,2) AS line_amount,
       t.total_amount                 AS invoice_total
FROM   invoice i
JOIN   membership ms   ON ms.membership_id = i.membership_id
JOIN   member m        ON m.member_id = ms.member_id
JOIN   plan p          ON p.plan_id = ms.plan_id
JOIN   invoice_line l  ON l.invoice_id = i.invoice_id
JOIN   invoice_total t ON t.invoice_id = i.invoice_id
WHERE  m.email = 'zainab@sahelfoods.com'
  AND  i.period_start = DATE '2025-01-01'
ORDER  BY l.line_no;

-- 4b. January against February: the plan and amount on each, with the
-- explanation built from the membership history (LAG compares each
-- invoice with the previous one).
SELECT invoice_number,
       to_char(period_start, 'Mon YYYY')   AS month,
       plan,
       total_amount,
       CASE
           WHEN prev_plan IS NULL       THEN 'First invoice in the period'
           WHEN prev_plan <> plan       THEN 'Plan changed from ' || prev_plan || ' to ' || plan
                                             || ' on ' || plan_start || ': fee went from '
                                             || prev_total || ' to ' || total_amount || ' GHS'
           WHEN prev_total <> total_amount THEN 'Same plan; amount changed (check the invoice lines)'
           ELSE 'Same plan and amount as the previous month'
       END                                 AS why_amount_differs
FROM (
    SELECT i.invoice_number, i.period_start, p.code AS plan, ms.start_date AS plan_start,
           t.total_amount,
           lag(p.code)         OVER w AS prev_plan,
           lag(t.total_amount) OVER w AS prev_total
    FROM   invoice i
    JOIN   membership ms   ON ms.membership_id = i.membership_id
    JOIN   member m        ON m.member_id = ms.member_id
    JOIN   plan p          ON p.plan_id = ms.plan_id
    JOIN   invoice_total t ON t.invoice_id = i.invoice_id
    WHERE  m.email = 'zainab@sahelfoods.com'
      AND  i.status <> 'VOID'
    WINDOW w AS (ORDER BY i.period_start)
) x
ORDER  BY period_start;

-- ---------------------------------------------------------------------
-- Q5. Which plan was a member on, on a given date?
-- Example: Bright Asare on 2025-01-10. Change the email and date to ask
-- about anyone else.
-- ---------------------------------------------------------------------
-- Finds the one membership whose date range contains the date (the
-- no-overlap constraint guarantees at most one), with the price in force that day.
SELECT m.first_name || coalesce(' ' || m.last_name, '') AS member,
       DATE '2025-01-10'                                 AS on_date,
       p.code                                            AS plan,
       ms.start_date                                     AS plan_held_from,
       ms.end_date                                       AS plan_held_until,
       pt.monthly_fee, pt.included_room_hours
FROM   member m
JOIN   membership ms ON ms.member_id = m.member_id
JOIN   plan p        ON p.plan_id = ms.plan_id
JOIN   plan_terms pt ON pt.plan_id = ms.plan_id
                    AND DATE '2025-01-10' BETWEEN pt.valid_from AND coalesce(pt.valid_to, 'infinity')
WHERE  m.email = 'bright@voltalabs.com'
  AND  DATE '2025-01-10' BETWEEN ms.start_date AND coalesce(ms.end_date, 'infinity');

-- ---------------------------------------------------------------------
-- Extra: who changed a booking or price, and when (the manager's audit need).
-- ---------------------------------------------------------------------
-- Lists the audit trail for one booking, oldest first, with the staff
-- member's name and only the fields that actually changed.
SELECT a.changed_at,
       s.full_name AS changed_by,
       a.action,
       (SELECT jsonb_object_agg(k, jsonb_build_object('from', a.old_values -> k, 'to', a.new_values -> k))
        FROM   jsonb_object_keys(coalesce(a.new_values, a.old_values)) AS k
        WHERE  a.action = 'UPDATE' AND a.old_values -> k IS DISTINCT FROM a.new_values -> k
       ) AS fields_changed
FROM   audit_log a
JOIN   staff s ON s.staff_id = a.changed_by_staff_id
WHERE  a.table_name = 'booking' AND a.row_pk = '44'
ORDER  BY a.changed_at, a.audit_id;
