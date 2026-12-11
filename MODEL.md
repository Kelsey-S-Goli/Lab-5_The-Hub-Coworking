# MODEL.md: The Hub Coworking data model

Draft data model for the modelling check-in, written before any schema.
The diagram sources are [docs/ConceptualERD.mmd](docs/ConceptualERD.mmd) and
[docs/LogicalERD.mmd](docs/LogicalERD.mmd). The copies below are embedded so they render on GitHub.

## 1. Conceptual ERD

**Purpose:** show the business's things and how they relate, in the business's own words.
It has no attributes, keys or data types. Many-to-many relationships (PLAN–FEATURE) are shown
as they are. They are resolved into junction tables only in the logical model.

**Reading the crow's-foot notation:**

| Symbol | Meaning |
|---|---|
| `\|\|` | exactly one |
| `o\|` | zero or one |
| `}\|` | one or more |
| `o{` | zero or more |

Free-form member and company notes are left out of the relational model on purpose
(see ambiguity log N1). The recommendation is a document store.

```mermaid
erDiagram

    COMPANY       |o--o{ MEMBER        : "employs"
    STAFF         ||--o{ CHANGE_RECORD : "makes"

    MEMBER        ||--|{ MEMBERSHIP    : "holds over time"
    PLAN          ||--o{ MEMBERSHIP    : "is taken up as"
    PLAN          ||--|{ PLAN_TERMS    : "is priced by (over time)"
    PLAN          }o--o{ FEATURE       : "includes"

    MEMBER        ||--o{ BOOKING       : "makes"
    RESOURCE      ||--o{ BOOKING       : "is reserved by"

    MEMBERSHIP    ||--o{ INVOICE       : "is billed through"
    INVOICE       ||--|{ INVOICE_LINE  : "is itemised by"

    BOOKING       ||--o{ CHANGE_RECORD : "has changes logged in"
    PLAN_TERMS    ||--o{ CHANGE_RECORD : "has changes logged in"
    MEMBERSHIP    ||--o{ CHANGE_RECORD : "has changes logged in"
    INVOICE       ||--o{ CHANGE_RECORD : "has changes logged in"
```

## 2. Logical ERD

**Purpose:** every entity with its attributes, primary keys (PK), foreign keys (FK) and unique
keys (UK), in third normal form. Types are generic (not tied to one database). The
PostgreSQL-specific types come in the physical DDL.

**Changes from the conceptual model:**
- PLAN }o--o{ FEATURE is resolved into the junction table PLAN_FEATURE.
- CHANGE_RECORD becomes AUDIT_LOG: one generic table, filled by triggers.

**Rules the physical schema will enforce** (noted here, built in the DDL):

| Rule | Entity | What it guarantees |
|---|---|---|
| R1 | BOOKING | No two active bookings for the same resource can overlap in time (exclusion constraint), so no double booking. |
| R2 | BOOKING | `start_at` and `end_at` fall on whole hours, and `end_at > start_at`. |
| R3 | MEMBERSHIP | One member can't hold two overlapping memberships. |
| R4 | PLAN_TERMS | One plan can't have two overlapping price versions. |
| R5 | MEMBER | `email` is unique regardless of case (`LINDA@` = `linda@`). |
| R6 | INVOICE | Totals are not stored; they're derived from INVOICE_LINE (3NF). |

```mermaid
erDiagram

    COMPANY {
        int       company_id   PK
        string    name         UK  "trading name, e.g. Volta Labs"
        timestamp created_at
    }

    MEMBER {
        int       member_id    PK
        string    first_name
        string    last_name
        string    email        UK  "unique, case-insensitive (R5)"
        string    phone            "nullable"
        int       company_id   FK  "nullable: freelancers have no company"
        date      joined_on
        string    status           "ACTIVE | SUSPENDED | LEFT"
    }

    STAFF {
        int       staff_id     PK
        string    full_name
        string    email        UK
        string    role             "MANAGER | FRONT_DESK | SYSTEM"
        boolean   is_active
    }

    PLAN {
        int       plan_id      PK
        string    code         UK  "FLEX | RESIDENT | STUDIO | VIRTUAL_OFFICE"
        string    name
        string    description      "nullable"
        boolean   is_active        "retired plans kept for history"
    }

    PLAN_TERMS {
        int       plan_terms_id       PK
        int       plan_id             FK
        decimal   monthly_fee             "GHS"
        int       included_room_hours     "per calendar month"
        decimal   extra_room_hour_fee     "GHS per hour over allowance"
        date      valid_from
        date      valid_to                "nullable = still current; no overlap per plan (R4)"
        int       set_by_staff_id     FK  "who changed the price"
        timestamp set_at                  "when the price was changed"
    }

    FEATURE {
        int       feature_id   PK
        string    code         UK  "DESK_ACCESS | MEETING_ROOMS | BUSINESS_ADDRESS | MAIL_HANDLING"
        string    description
    }

    PLAN_FEATURE {
        int       plan_id      PK, FK
        int       feature_id   PK, FK
    }

    MEMBERSHIP {
        int       membership_id        PK
        int       member_id            FK
        int       plan_id              FK
        date      start_date
        date      end_date                 "nullable = current plan; no overlap per member (R3)"
        int       created_by_staff_id  FK  "who moved the member onto this plan"
        timestamp created_at
    }

    RESOURCE {
        int       resource_id    PK
        string    name           UK  "Room A, Desk 1, ..."
        string    resource_type      "ROOM | DESK"
        int       capacity           "seats"
        boolean   is_active
    }

    BOOKING {
        int       booking_id           PK
        int       member_id            FK
        int       resource_id          FK
        timestamp start_at                 "whole hour (R2)"
        timestamp end_at                   "whole hour, > start_at; no overlap per resource (R1)"
        string    status                   "CONFIRMED | CANCELLED"
        int       created_by_staff_id  FK
        timestamp created_at
    }

    INVOICE {
        int       invoice_id           PK
        string    invoice_number       UK  "INV-001 ..."
        int       membership_id        FK  "the plan the member was on when it was raised"
        date      period_start             "billing month, e.g. 2025-01-01"
        date      period_end
        date      issued_on
        date      due_on
        string    status                   "DRAFT | ISSUED | PAID | VOID"
        int       issued_by_staff_id   FK
    }

    INVOICE_LINE {
        int       invoice_line_id  PK
        int       invoice_id       FK
        int       line_no              "UK together with invoice_id"
        string    line_type            "MEMBERSHIP_FEE | EXTRA_ROOM_HOURS | ADJUSTMENT"
        string    description
        decimal   quantity
        decimal   unit_price           "price charged at the time, frozen"
    }

    AUDIT_LOG {
        bigint    audit_id         PK
        string    table_name           "booking, plan_terms, membership, invoice, ..."
        string    row_pk               "PK of the changed row"
        string    action               "INSERT | UPDATE | DELETE"
        json      old_values           "nullable on INSERT"
        json      new_values           "nullable on DELETE"
        int       changed_by_staff_id  FK
        timestamp changed_at
    }

    COMPANY      |o--o{ MEMBER        : "employs"
    MEMBER       ||--|{ MEMBERSHIP    : "holds"
    PLAN         ||--o{ MEMBERSHIP    : "taken up as"
    PLAN         ||--|{ PLAN_TERMS    : "priced by"
    PLAN         ||--o{ PLAN_FEATURE  : "has"
    FEATURE      ||--o{ PLAN_FEATURE  : "belongs to"
    MEMBER       ||--o{ BOOKING       : "makes"
    RESOURCE     ||--o{ BOOKING       : "reserved by"
    MEMBERSHIP   ||--o{ INVOICE       : "billed through"
    INVOICE      ||--|{ INVOICE_LINE  : "itemised by"

    STAFF        ||--o{ PLAN_TERMS    : "sets"
    STAFF        ||--o{ MEMBERSHIP    : "records"
    STAFF        ||--o{ BOOKING       : "creates"
    STAFF        ||--o{ INVOICE       : "issues"
    STAFF        ||--o{ AUDIT_LOG     : "is recorded in"
```

## 3. Ambiguity log

What the brief and sample data left unclear, the decision taken, and why. "Today" is 2025-02-28.

### Bookings

| # | Unclear | Decision | Why |
|---|---|---|---|
| B1 | One row per hour, or one row per booking? | A booking is stored once, as a time span: `start_at` and `end_at` on the hour, for example 09:00–12:00 for a 3-hour meeting. When loading the sample data, each CSV row becomes a 1-hour booking. | A time range lets the database reject *any* overlap, not just two bookings with the same start hour. |
| B2 | Room A, 2025-02-20 11:00 is booked twice (#44 Nii Armah, #45 Zainab Musah). | Booking #44 (Nii Armah) is kept because it was recorded first. Booking #45 (Zainab Musah) is left out of the seed data and reported to the manager, who decides which one really happened. | The new schema can't hold both. |
| B3 | What happens to a cancelled booking? | The booking row stays in the database with its status set to `CANCELLED`, and nothing is deleted. Only `CONFIRMED` bookings count toward double-booking checks, utilisation and billing, so the freed slot can be booked again. | Deleting it would lose the history needed for disputes. |
| B4 | Who can book? | A booking is accepted only if the member holds a membership that is active on the booking date. A former member, or someone whose membership hasn't started yet, can't book. | Bookings are a membership benefit. |
| B5 | Are bookings limited to opening hours? Do holidays count? | Bookings outside 09:00–17:00 or at weekends are allowed. Those hours are used only to work out room utilisation. Every weekday counts as available, because no holiday calendar was given: February 2025 = 20 days × 8 h = 160 h per room. | The brief never forbids out-of-hours bookings, and no holidays were given. |

### Members

| # | Unclear | Decision | Why |
|---|---|---|---|
| M1 | Is "Freelance" a company? | Members listed as "Freelance" are stored with no company (`company_id` left empty). Only real organisations, such as Volta Labs or Owusu & Co, become rows in the COMPANY table. | It's a work status. Treating it as a company would group strangers together. |
| M2 | `LINDA@owusuco.com` (no company) vs `linda@owusuco.com`. | Both are treated as one member, Linda Owusu of Owusu & Co. Email addresses are compared without regard to case, so the database refuses a second member whose email differs only in capitals. | Email is the only identifier, and in practice it isn't case-sensitive. |
| M3 | Efua (`efua@greenghana.org`) has invoices but no bookings or name. | She is seeded as a member with first name "Efua" (taken from her email) and no last name. Her plan is STUDIO, because her 2,000 GHS invoices match that fee. Her company, "Green Ghana", is guessed from her email domain and needs confirming. | She is the member with no activity that the queries must still include. |
| M4 | When did memberships start? | Every member's first membership starts on 2025-01-01. For a member in the plan-change log, that first membership ends when the change takes effect and a new one begins (see P1). | No data before January 2025. |
| M5 | Can a member be deleted? | Once a member has any booking or invoice, the database refuses to delete them. When they leave, their status is set to `LEFT` and all their history stays. | It keeps past bookings and invoices explainable. |

### Plans and history

| # | Unclear | Decision | Why |
|---|---|---|---|
| P1 | When does a plan change take effect? | A plan change closes the member's current membership on the day before `changed_on` and opens a new one from `changed_on`. For example, Bright Asare is RESIDENT from 2025-01-01 to 2025-01-14 and STUDIO from 2025-01-15. | No gaps or overlaps, so "plan on date X" always has one answer. |
| P2 | Were January's prices the same as today's? | Each plan gets one price version, valid from 2025-01-01, holding the fee, included hours and extra-hour rate from `plans.csv`. A future price change closes that version and adds a new one, recording who made the change and when. | No price history was given. New versions can be added without touching old invoices. |
| P3 | Do included hours cover desks? | Only room bookings count against a plan's included hours. Desk bookings are part of the membership, use none of the allowance, and are never charged by the hour. | The column is `included_room_hours`, and there is no desk rate. |
| P4 | What does "changed by" record, and for which changes? | Every change is tied to a STAFF member: the manager becomes the first staff row. Database triggers write each insert, update and delete on bookings, prices, memberships and invoices to AUDIT_LOG, with who made it, when, and the old and new values. | The brief asks who and when. Triggers mean the application can't skip the log. |
| P5 | How is the virtual office modelled? Does it include room hours? | The virtual office is added as an ordinary plan whose features are BUSINESS_ADDRESS and MAIL_HANDLING, without DESK_ACCESS. Whether it includes meeting-room hours is left to the manager, and that answer is just a setting on the plan's price version (included room hours). | A new plan type is new rows, not a schema change. The room-hours question is a pricing decision for the business. |

### Invoices

| # | Unclear | Decision | Why |
|---|---|---|---|
| I1 | Which plan applies when a member changes plan mid-month? | An invoice is charged at the plan the member holds on the last day of the billing month. The full monthly fee applies, with no part-month charge. The invoice stores a link to that exact membership, so its plan can always be looked up later. | It's the only rule that fits the data: Bright moved to STUDIO on 15 Jan and was billed 2,000 for January, while Zainab moved to FLEX on 1 Feb and was billed 900 for January. |
| I2 | Invoices equal the plan fee, but plans have an extra-hour rate. | Every invoice has a line for the monthly fee. When a member's room hours exceed their allowance, a second line charges the extra hours at the plan's rate. The invoice total is the sum of its lines. Nobody went over in the sample, so the sample invoices have one line each. | The invoice can then explain its own amount. |
| I3 | Bill the member or their company ("Invoice to the company")? | Invoices are raised against the member, through their membership. A preference such as "Invoice to the company, attention accounts" stays in the notes until the manager asks for company billing as a rule. | Every invoice in the data is addressed to a member. |

### Notes

| # | Unclear | Decision | Why |
|---|---|---|---|
| N1 | Do free-form notes belong in the main database? | Notes aren't stored in the relational tables. They are kept separately, keyed by member or company id; the full recommendation is in the design rationale. Any note that is really a business rule, such as company billing or team size, is flagged to the manager to become a proper column. | They vary in shape and are never filtered or totalled. Rules hidden in text can't be enforced. |
| N2 | The same note is repeated on every booking row, and one row for Linda (#46) has it blank. Do notes belong to a booking, and does a blank mean the note was removed? | Notes belong to the member (or their company), not to any single booking, so each member's note is kept once. A blank value on one booking row doesn't count as deleting it: the last non-blank note is kept. | The same text repeats across all of a member's bookings, so it describes the person, not the booking. Row #46 is also the malformed one (uppercase email, no company), so its blank is a data-entry gap, not a deliberate removal. |

### To confirm with the manager

B2 (which double booking is real), M3 (Efua's details), P5 (virtual-office room hours), I3 (company billing).
