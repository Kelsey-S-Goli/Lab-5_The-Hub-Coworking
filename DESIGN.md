# Design rationale: The Hub Coworking

This explains the key decisions behind the schema in [sql/02_schema.sql](sql/02_schema.sql).
The model it implements, and every judgement call on unclear data, are in [MODEL.md](MODEL.md).

## 1. Key modelling decisions

| Decision | Why |
|---|---|
| **A member's plan is a history, not a column.** `membership` has one row per plan a member held, with `start_date` and `end_date`. A plan change closes one row and opens another. | This is the brief's central complaint: "when a member moves to a different plan, the old plan is lost". With dated rows, "which plan was Bright on, on 10 January?" (Q5) is a lookup, not guesswork. |
| **Prices are versioned too.** `plan_terms` holds each plan's fee, included room hours and extra-hour rate, with the dates each version applied, and who set it and when. | "When a price is changed, she wants to know who changed it and when." A price rise must not change what an old invoice says. |
| **An invoice points to a membership, not just a member.** | That is what records "which plan the member was on when it was raised". It's the only rule that fits the data: Bright changed plan mid-January and was billed his new plan, while Zainab changed on 1 February and was billed her old plan for January (log I1). |
| **Invoices are itemised.** Each `invoice_line` stores a quantity and the unit price charged at the time. | A disputed invoice can then explain itself (Q4). The extra-room-hours rate in `plans.csv` has a place to go. |
| **A booking is a time range** (`start_at` to `end_at`), not one row per hour. | The database can then compare ranges and refuse *any* overlap, including a 2-hour booking that clips a 1-hour one. One business event stays one row. |
| **Staff are real rows, and every change names one.** Each connection declares its staff member (`hub.staff_id`). Triggers write every insert, update and delete on bookings, prices, memberships and invoices to an append-only `audit_log`, with the old and new values. | "Who changed it and when" can't depend on each application remembering to log. A write with no staff member is refused. |
| **A plan's contents are data.** `feature` and `plan_feature` say what each plan includes (desk access, meeting rooms, business address, mail handling). | This is how the virtual office arrives without a rebuild (section 4), and what the improvement builds on (section 6). |

## 2. Normalisation to third normal form

The spreadsheet export breaks normal form in the usual ways. Each problem was fixed by moving facts to the table whose key they depend on:

| Problem in the CSVs | Normal form broken | Where the fact lives now |
|---|---|---|
| Every booking row repeats the member's name, company, email and notes. | 3NF: they depend on the member, not the booking (booking → email → name). | `member` and `company`, stored once. That's why Linda could appear as both `linda@` and `LINDA@` with no company. |
| `current_plan` on a booking shows *today's* plan, not the plan at the time. | 2NF/3NF: the plan depends on (member, date), not the booking. | `membership`, which is dated. |
| Plan price and included hours are typed into each invoice's amount. | 3NF: they depend on the plan and the date. | `plan_terms`, which is versioned. |
| An invoice stores only a total. | The total is derived data. | `invoice_line` rows. The total is the `invoice_total` view, never stored (R6). |
| A plan's included features (coming soon). | A repeating group, if done as columns. | The `plan_feature` junction table (resolves the plan–feature many-to-many). |

**One deliberate exception, and why it isn't redundancy.** `invoice_line.unit_price` looks derivable from `plan_terms`, but it isn't the same fact. It's the price *charged on that invoice*, a legal record frozen when the invoice was issued. If a manual adjustment or a future price correction is ever made, the invoice must still say what the member was actually asked to pay. The seed script checks that every rebuilt invoice equals `invoices.csv` exactly.

## 3. Constraints and referential actions

**The rule that must never break** is that a room or desk can't be booked twice for the same hour. It is a PostgreSQL *exclusion constraint*:

```sql
CONSTRAINT booking_no_double_booking EXCLUDE USING gist (
    resource_id WITH =,
    tstzrange(start_at, end_at, '[)') WITH &&
) WHERE (status = 'CONFIRMED')
```

Two confirmed bookings of the same resource whose time ranges overlap can't both exist, whatever application wrote them. Cancelled bookings stay for disputes but stop blocking the slot. The raw data's double booking (Room A, 2025-02-20 11:00, bookings 44 and 45) is refused if you try to load it. [sql/04_constraint_tests.sql](sql/04_constraint_tests.sql) proves this and 13 other rules.

Other rules enforced by design:

| Rule | How it's enforced |
|---|---|
| Bookings are whole hours, and end after they start | `CHECK` constraints |
| One plan per member per day | Exclusion constraint on `membership` |
| One price per plan per day | Exclusion constraint on `plan_terms` |
| An email can't be registered twice in different case | `citext` + `UNIQUE` |
| A booking needs an active membership on its date | Trigger |
| An invoice uses the membership active at the end of its period | Trigger |
| One live invoice per membership per month | Partial unique index (a `VOID` invoice can be re-issued) |
| The audit log can't be edited or deleted | Trigger |

**Referential actions**, each chosen as a business rule:

| Foreign key | On delete | Business reason |
|---|---|---|
| booking → member / resource | `RESTRICT` | A member or room with bookings is history; deleting it would make past bookings unexplainable. A leaving member is marked `LEFT` instead. |
| membership → member / plan | `RESTRICT` | Plans and memberships explain old invoices. A retired plan is set `is_active = false`, not deleted. |
| invoice → membership | `RESTRICT` | Invoices are legal records; what they were raised under must survive. |
| invoice_line → invoice | `CASCADE` | A line has no meaning without its invoice. Invoices are voided rather than deleted, so this only matters for a draft created in error. |
| plan_feature → plan | `CASCADE` | The feature list is part of the plan. |
| plan_feature → feature | `RESTRICT` | A feature still sold in some plan can't disappear. |
| member → company | `RESTRICT` | Deleting a company must not silently turn its members into freelancers. |
| anything → staff | `RESTRICT` | Staff named in the audit trail must stay identifiable. |

No foreign key cascades updates, because every key is a surrogate identity that never changes.

## 4. Taking on the virtual office without a rebuild

The virtual-office membership (business address and mail handling, no desk) needs **no new tables or columns**. Launching it is three inserts:

```sql
INSERT INTO plan (code, name, description)
VALUES ('VIRTUAL_OFFICE', 'Virtual Office', 'Business address and mail handling, no desk');

INSERT INTO plan_terms (plan_id, monthly_fee, included_room_hours, extra_room_hour_fee, valid_from)
SELECT plan_id, 250, 0, 60, DATE '2025-03-01' FROM plan WHERE code = 'VIRTUAL_OFFICE';  -- price is the manager's call

INSERT INTO plan_feature (plan_id, feature_id)
SELECT p.plan_id, f.feature_id FROM plan p, feature f
WHERE  p.code = 'VIRTUAL_OFFICE' AND f.code IN ('BUSINESS_ADDRESS', 'MAIL_HANDLING');
```

It works because:
- Plans are rows, so a new kind of plan is a new row.
- What a plan *includes* is a set of features, not a fixed set of columns like `has_desk`. A future benefit (say, phone answering) is one more `feature` row.
- Memberships, invoices, revenue (Q2) and the plan-on-a-date lookup (Q5) already work for any plan, so the virtual office shows up in every report straight away.
- With the improvement in section 6, the database also stops virtual-office members from booking desks.

[sql/06_improvement_entitlements.sql](sql/06_improvement_entitlements.sql) runs this launch against the real schema, in a transaction it rolls back.

## 5. Free-form notes: relational table or document store?

**Recommendation:** treat notes as **documents**, kept out of the relational core. At the Hub's current size, store them as a JSONB document collection *inside* the same PostgreSQL database, not in a separate document database. Promote any note that is really a business rule into a proper column.

**Why they are documents, not relational data:**
- Their shape varies by member and company, and the manager expects it to keep varying ("preferences and special arrangements"). Forcing them into columns would mean a schema change for each new kind of note, or a pile of mostly empty columns.
- Nothing in the business questions filters, joins or totals them. They are read whole, alongside a member's record.
- In the export they're repeated on every booking row, which shows they describe a person or company, not a transaction (log N2).

**Why not a separate document database (e.g. MongoDB), at least for now:**
- The Hub has a handful of members. A second database means a second backup, a second set of access controls, and a second place for staff to look, all for a few kilobytes of text.
- PostgreSQL's `jsonb` gives the document flexibility that matters (any shape, indexable if needed) while keeping the notes in the same transaction, backup and permissions as the member they describe. Deleting or merging a member can't leave notes behind.
- If notes later grow into something large and independent, such as attachments, long conversation histories or a separate CRM team, a dedicated document store becomes worth its cost. Keying the notes by `member_id` / `company_id` now keeps that move easy.

**Not every "note" is a note.** "Invoice to the company, attention accounts" and "Team of four, books Room B weekly" are business rules hiding in free text. If the manager confirms them, they become proper structure: a billing-contact column on `company`, and a `capacity` on `resource`. Then they can be enforced and queried. They are flagged for her in the ambiguity log (N1, I3).

## 6. Improvement beyond the brief: plan features decide what a member may book

**What it does:** a trigger accepts a booking only if the member's plan, *on the booking date*, includes that kind of resource. Desks need `DESK_ACCESS` and rooms need `MEETING_ROOMS`. See [sql/06_improvement_entitlements.sql](sql/06_improvement_entitlements.sql).

**Value to the business:**
- **It protects revenue at the virtual-office launch.** The new plan is cheaper because it has no desk. Without this rule, nothing stops a virtual-office member from booking desks every day, getting the product the 300–2,000 GHS physical plans pay for. Front-desk staff would have to remember a rule the system could enforce.
- **The manager controls it without a developer.** Deciding that virtual office *does* include meeting rooms is one `plan_feature` row. The demonstration shows a room booking refused, the feature added, and the same booking accepted.
- **It follows history correctly.** It uses the plan held on the *booking date*, so a member who changes plan mid-month gets the right entitlement on each side of the change. That's the same history principle as the rest of the model.
- **It costs nothing for today's members.** All three current plans include desks and rooms, so every existing booking and the Java demo still pass.

## 7. Assumptions not covered by the ambiguity log

- **Invoice due date:** 14 days after issue. No due dates were given, and the schema needs one.
- **Staff:** two accounts are seeded, "Hub Manager" (who made the CSV plan changes) and "Data Migration" (which performed the load). Their emails are placeholders for the Hub to replace.
- **CSV booking ids are kept,** so a disputed booking can be traced back to the original export. New bookings continue numbering after them.
