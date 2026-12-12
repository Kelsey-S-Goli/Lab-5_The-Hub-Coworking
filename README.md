# The Hub Coworking: data foundation

Database Fundamentals applied lab. The Hub rents meeting rooms and desks by the hour to
members on monthly plans. This repository models its data, builds it in PostgreSQL,
answers its business questions, and wraps two entities in a JDBC data-access layer.

## Where each deliverable is

| # | Deliverable | Files |
|---|---|---|
| 1 | Conceptual and logical ERD, ambiguity log | [MODEL.md](MODEL.md), [docs/](docs/) |
| 2 | Schema (3NF, keys, constraints, audit), seed data | [sql/02_schema.sql](sql/02_schema.sql), [sql/03_seed.sql](sql/03_seed.sql), [sql/04_constraint_tests.sql](sql/04_constraint_tests.sql) |
| 3 | SQL answers to the business questions | [sql/05_business_queries.sql](sql/05_business_queries.sql) |
| 4 | Java JDBC data-access layer (Member, Booking) and demo | [java/](java/) |
| 5 | Design rationale | [DESIGN.md](DESIGN.md) |
| 6 | Improvement beyond the brief | [sql/06_improvement_entitlements.sql](sql/06_improvement_entitlements.sql), DESIGN.md section 6 |

The starting material is in [data/](data/) (raw CSV exports) and
[BUSINESS_QUESTIONS.md](BUSINESS_QUESTIONS.md).

## Running it

Needs Docker and, for the Java demo, JDK 21+ and Maven.

**1. Start PostgreSQL 18** (port 5433). Set your own password in `.env` first:

```powershell
Copy-Item .env.example .env
docker compose up -d
```

**2. Run the SQL scripts in order.** Each script can be re-run: the schema script rebuilds from scratch.

```powershell
foreach ($f in '00_raw_load','01_raw_checks','02_schema','03_seed','04_constraint_tests','05_business_queries','06_improvement_entitlements') {
    docker exec -i hub-postgres psql -U postgres -d hub_coworking -v ON_ERROR_STOP=1 -f "/sql/$f.sql"
}
```

| Script | What it does |
|---|---|
| `00_raw_load.sql` | Loads the CSVs as-is into a scratch schema `raw` |
| `01_raw_checks.sql` | Finds the row that breaks the main rule: Room A double-booked on 2025-02-20 11:00 (bookings 44 and 45) |
| `02_schema.sql` | Creates the real schema `hub` |
| `03_seed.sql` | Cleans `raw` into `hub`; reports the one booking left out and why |
| `04_constraint_tests.sql` | Tries to break each rule; every line should read PASS |
| `05_business_queries.sql` | Answers Q1-Q5 (plus an audit-trail query) |
| `06_improvement_entitlements.sql` | Adds the improvement and demonstrates a virtual-office launch (rolled back) |

**3. Run the Java demo**, which reads the database password from `.env`:

```powershell
cd java
mvn -q compile exec:java
```

**Browsing the data:** connect pgAdmin 4 (or any client) to `localhost:5433`, database
`hub_coworking`, user `postgres`, with your `.env` password. The tables are in the `hub` schema.
