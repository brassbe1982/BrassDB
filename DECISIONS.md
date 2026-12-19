# BrassDB decisions

Each decision records what was decided, when, by whom, and why. A fork of any
dependency needs its own entry here, with the evidence, before work starts
(development plan, "Rules for any fork").

Source: "BrassDB development plan" (Claude Doc), approved by BRASS on
2026-12-18 with all four recommendations accepted.

## D1. PostgreSQL driver: RPostgres, not RPostgreSQL

- Decided: 2026-12-18, by BRASS.
- Decision: BrassDB imports RPostgres (1.5.0, MIT). RPostgreSQL (0.7-8, GPL-3)
  in the sources folder is not used.
- Why: a GPL-3 fork shipped to a customer server would have to be offered under
  GPL-3 with source, which rules out a proprietary BrassDB.enterprise.
  RPostgres is MIT, DBI-native, and is the driver the architecture
  specification names. LISTEN/NOTIFY, COPY and interrupts are reachable through
  its public functions, so no fork is needed today.

## D2. Licence model: open core

- Decided: 2026-12-18, by BRASS.
- Decision: BrassDB (this package) is MIT-licensed and can go to CRAN.
  BrassDB.enterprise is a separate, proprietary companion package, created only
  when the first closed feature exists.
- Consequences:
  - Nothing proprietary goes into this repository.
  - Any LGPL work (for example an RSQLite build with the session extension)
    ships as its own LGPL companion package with source.
  - Before release, check the name "BrassDB" on CRAN (phase 7).

## D3. PostgreSQL hosting for the first clinic: decided at phase 4

- Decided: 2026-12-18, by BRASS.
- Decision: the choice between a server at the clinic, a cloud virtual machine
  and a managed PostgreSQL service is deferred to the start of phase 4.
- Until then: development and CI use a local or containerised PostgreSQL only.
  No clinic data leaves its current location.

## D4. Multi-clinic model: one database per customer, clinic_id per site

- Decided: 2026-12-18, by BRASS.
- Decision: each customer gets its own database. A customer with several sites
  has a `clinic_id` column on its tables, enforced by row-level security on
  PostgreSQL and by BrassDB query helpers on SQLite (phase 5).

## D3 outcome. PostgreSQL on a server at the clinic

- Decided: 2026-12-19, by BRASS (phase 4). Data stays in Burkina Faso; CAIMS
  moves from shinyapps.io to Shiny Server at the clinic. Rehearsal on the
  owner's PC accepted on 2026-12-19. Cutover date: not yet set.

## D5. How clinic scoping is enforced (phase 5)

- Decided: 2026-12-19, in phase 5, within D4.
- Row-level security policy `brass_clinic` on every site table, reading the
  setting `brass.clinic_id`. It fails closed: no clinic set, no rows, and an
  insert without a clinic is refused.
- The app connects with a login that does not own the tables (CAIMS:
  `caims_app`). Owners and superusers bypass the policy by design: migrations
  and restores run as the owner.
- Backups and consolidated reports need every clinic's rows, so the backup and
  report logins get `BYPASSRLS` (`caims_backup`, `caims_report`), and
  `brass_backup()` runs `pg_dump` as `backup_user`.
- On SQLite there is no row-level security: the column is added and the app
  filters by `brass_clinic_id()`. Multi-site customers run on PostgreSQL.
- CAIMS: 93 tables scoped; the shared tables (users, roles, settings, chart of
  accounts, catalogues, insurers, suppliers, corporate clients, logs) are
  listed in CAIMS `config/clinic_scope.R`.

## D6. Phase 6 (analytics) not started: no trigger met

- Recorded: 2026-12-19. The plan starts phase 6 only when a dashboard query
  exceeds 2 s at the 95th percentile on PostgreSQL, a table passes about
  5 million rows, or consolidated reporting across clinics is required.
- Measured: p99 below 45 ms at 250 virtual users (phase 4 load test); the
  largest CAIMS table holds a few hundred rows; the first clinic has one site.
  None is met, so DuckDB stays a suggested package, unused.
- Re-check at each new customer site and every six months of production data.

## Standing rules (from the plan)

- Development uses the simulated fixture `tests/fixtures/caims_test_fixture.db`
  only. No live clinic database is opened.
- `config/.caims_secret` in CAIMS is never opened.
- `sources\caims-frontier` is never edited in place. CAIMS work happens on a git
  branch or a copy.
- No deploys to shinyapps.io; the deployed app folder is not touched.
- No engine source is forked or vendored before phase 7 and a recorded fork gate.
- Functions use the `brass_` prefix (CAIMS already defines `db_*` helpers).

## Fork gates

None opened. See the plan's "Differentiation roadmap for each dependency".
