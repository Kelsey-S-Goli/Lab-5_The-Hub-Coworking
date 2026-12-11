# Ambiguity Log

What the brief and sample data left unclear, the decision taken, and why. "Today" is 2025-02-28.

## Bookings

| # | Unclear | Decision | Why |
|---|---|---|---|
| B1 | One row per hour, or one row per booking? | A booking is stored once, as a time span: `start_at` and `end_at` on the hour, for example 09:00–12:00 for a 3-hour meeting. When loading the sample data, each CSV row becomes a 1-hour booking. | A time range lets the database reject *any* overlap, not just two bookings with the same start hour. |
| B2 | Room A, 2025-02-20 11:00 is booked twice (#44 Nii Armah, #45 Zainab Musah). | Booking #44 (Nii Armah) is kept because it was recorded first. Booking #45 (Zainab Musah) is left out of the seed data and reported to the manager, who decides which one really happened. | The new schema can't hold both. |
| B3 | What happens to a cancelled booking? | The booking row stays in the database with its status set to `CANCELLED`, and nothing is deleted. Only `CONFIRMED` bookings count toward double-booking checks, utilisation and billing, so the freed slot can be booked again. | Deleting it would lose the history needed for disputes. |
| B4 | Who can book? | A booking is accepted only if the member holds a membership that is active on the booking date. A former member, or someone whose membership hasn't started yet, can't book. | Bookings are a membership benefit. |
| B5 | Are bookings limited to opening hours? Do holidays count? | Bookings outside 09:00–17:00 or at weekends are allowed. Those hours are used only to work out room utilisation. Every weekday counts as available, because no holiday calendar was given: February 2025 = 20 days × 8 h = 160 h per room. | The brief never forbids out-of-hours bookings, and no holidays were given. |

## Members

| # | Unclear | Decision | Why |
|---|---|---|---|
| M1 | Is "Freelance" a company? | Members listed as "Freelance" are stored with no company (`company_id` left empty). Only real organisations, such as Volta Labs or Owusu & Co, become rows in the COMPANY table. | It's a work status. Treating it as a company would group strangers together. |
| M2 | `LINDA@owusuco.com` (no company) vs `linda@owusuco.com`. | Both are treated as one member, Linda Owusu of Owusu & Co. Email addresses are compared without regard to case, so the database refuses a second member whose email differs only in capitals. | Email is the only identifier, and in practice it isn't case-sensitive. |
| M3 | Efua (`efua@greenghana.org`) has invoices but no bookings or name. | She is seeded as a member with first name "Efua" (taken from her email) and no last name. Her plan is STUDIO, because her 2,000 GHS invoices match that fee. Her company, "Green Ghana", is guessed from her email domain and needs confirming. | She is the member with no activity that the queries must still include. |
| M4 | When did memberships start? | Every member's first membership starts on 2025-01-01. For a member in the plan-change log, that first membership ends when the change takes effect and a new one begins (see P1). | No data before January 2025. |
| M5 | Can a member be deleted? | Once a member has any booking or invoice, the database refuses to delete them. When they leave, their status is set to `LEFT` and all their history stays. | It keeps past bookings and invoices explainable. |

## Plans and history

| # | Unclear | Decision | Why |
|---|---|---|---|
| P1 | When does a plan change take effect? | A plan change closes the member's current membership on the day before `changed_on` and opens a new one from `changed_on`. For example, Bright Asare is RESIDENT from 2025-01-01 to 2025-01-14 and STUDIO from 2025-01-15. | No gaps or overlaps, so "plan on date X" always has one answer. |
| P2 | Were January's prices the same as today's? | Each plan gets one price version, valid from 2025-01-01, holding the fee, included hours and extra-hour rate from `plans.csv`. A future price change closes that version and adds a new one, recording who made the change and when. | No price history was given. New versions can be added without touching old invoices. |
| P3 | Do included hours cover desks? | Only room bookings count against a plan's included hours. Desk bookings are part of the membership, use none of the allowance, and are never charged by the hour. | The column is `included_room_hours`, and there is no desk rate. |
| P4 | What does "changed by" record, and for which changes? | Every change is tied to a STAFF member: the manager becomes the first staff row. Database triggers write each insert, update and delete on bookings, prices, memberships and invoices to AUDIT_LOG, with who made it, when, and the old and new values. | The brief asks who and when. Triggers mean the application can't skip the log. |
| P5 | How is the virtual office modelled? Does it include room hours? | The virtual office is added as an ordinary plan whose features are BUSINESS_ADDRESS and MAIL_HANDLING, without DESK_ACCESS. Whether it includes meeting-room hours is left to the manager, and that answer is just a setting on the plan's price version (included room hours). | A new plan type is new rows, not a schema change. The room-hours question is a pricing decision for the business. |

## Invoices

| # | Unclear | Decision | Why |
|---|---|---|---|
| I1 | Which plan applies when a member changes plan mid-month? | An invoice is charged at the plan the member holds on the last day of the billing month. The full monthly fee applies, with no part-month charge. The invoice stores a link to that exact membership, so its plan can always be looked up later. | It's the only rule that fits the data: Bright moved to STUDIO on 15 Jan and was billed 2,000 for January, while Zainab moved to FLEX on 1 Feb and was billed 900 for January. |
| I2 | Invoices equal the plan fee, but plans have an extra-hour rate. | Every invoice has a line for the monthly fee. When a member's room hours exceed their allowance, a second line charges the extra hours at the plan's rate. The invoice total is the sum of its lines. Nobody went over in the sample, so the sample invoices have one line each. | The invoice can then explain its own amount. |
| I3 | Bill the member or their company ("Invoice to the company")? | Invoices are raised against the member, through their membership. A preference such as "Invoice to the company, attention accounts" stays in the notes until the manager asks for company billing as a rule. | Every invoice in the data is addressed to a member. |

## Notes

| # | Unclear | Decision | Why |
|---|---|---|---|
| N1 | Do free-form notes belong in the main database? | Notes aren't stored in the relational tables. They are kept separately, keyed by member or company id; the full recommendation is in the design rationale. Any note that is really a business rule, such as company billing or team size, is flagged to the manager to become a proper column. | They vary in shape and are never filtered or totalled. Rules hidden in text can't be enforced. |
| N2 | The same note is repeated on every booking row, and one row for Linda (#46) has it blank. Do notes belong to a booking, and does a blank mean the note was removed? | Notes belong to the member (or their company), not to any single booking, so each member's note is kept once. A blank value on one booking row doesn't count as deleting it: the last non-blank note is kept. | The same text repeats across all of a member's bookings, so it describes the person, not the booking. Row #46 is also the malformed one (uppercase email, no company), so its blank is a data-entry gap, not a deliberate removal. |

## To confirm with the manager

B2 (which double booking is real), M3 (Efua's details), P5 (virtual-office room hours), I3 (company billing).
