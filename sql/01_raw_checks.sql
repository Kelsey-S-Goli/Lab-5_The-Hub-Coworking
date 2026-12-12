-- =====================================================================
-- 01_raw_checks.sql: find the rows in the raw data that break the
-- business's main rule: a room or desk can never be booked twice for the
-- same hour.
--
-- Run after 00_raw_load.sql:
--   docker exec -i hub-postgres psql -U postgres -d hub_coworking -f /sql/01_raw_checks.sql
-- =====================================================================

-- Check 1: which resource-and-hour slots are booked more than once?
-- Groups the bookings by resource and starting hour; any group with more
-- than one row is a double booking.
SELECT resource,
       hour_starting::timestamp            AS hour_starting,
       count(*)                            AS times_booked,
       string_agg(booking_id, ', ' ORDER BY booking_id::int) AS booking_ids
FROM   raw.bookings
GROUP  BY resource, hour_starting::timestamp
HAVING count(*) > 1
ORDER  BY hour_starting;

-- Check 2: the clashing rows in full, so we can see who is involved.
-- Joins each booking to any other booking of the same resource at the same
-- hour (b2.booking_id <> b1.booking_id), and lists every row that has a clash.
SELECT b1.booking_id::int  AS booking_id,
       b1.resource,
       b1.hour_starting::timestamp AS hour_starting,
       b1.member_name,
       b1.member_email
FROM   raw.bookings b1
WHERE  EXISTS (
         SELECT 1
         FROM   raw.bookings b2
         WHERE  b2.resource                 = b1.resource
           AND  b2.hour_starting::timestamp = b1.hour_starting::timestamp
           AND  b2.booking_id              <> b1.booking_id
       )
ORDER  BY b1.booking_id::int;
