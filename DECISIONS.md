# BrassDB decisions

Each decision records what was decided, when, by whom, and why. A fork
of any dependency needs its own entry here, with the evidence, before
work starts (development plan, “Rules for any fork”).

Source: “BrassDB development plan” (Claude Doc), approved by BRASS on
2026-12-18 with all four recommendations accepted.

## D1. PostgreSQL driver: RPostgres, not RPostgreSQL

- Decided: 2026-12-18, by BRASS.
- Decision: BrassDB imports RPostgres (1.5.0, MIT). RPostgreSQL (0.7-8,
  GPL-3) in the sources folder is not used.
- Why: a GPL-3 fork shipped to a customer server would have to be
  offered under GPL-3 with source, which rules out a proprietary
  BrassDB.enterprise. RPostgres is MIT, DBI-native, and is the driver
  the architecture specification names. LISTEN/NOTIFY, COPY and
  interrupts are reachable through its public functions, so no fork is
  needed today.

## D2. Licence model: open core

- Decided: 2026-12-18, by BRASS.
- Decision: BrassDB (this package) is MIT-licensed and can go to CRAN.
  BrassDB.enterprise is a separate, proprietary companion package,
  created only when the first closed feature exists.
- Consequences:
  - Nothing proprietary goes into this repository.
  - Any LGPL work (for example an RSQLite build with the session
    extension) ships as its own LGPL companion package with source.
  - Before release, check the name “BrassDB” on CRAN (phase 7).

## D3. PostgreSQL hosting for the first clinic: decided at phase 4

- Decided: 2026-12-18, by BRASS.
- Decision: the choice between a server at the clinic, a cloud virtual
  machine and a managed PostgreSQL service is deferred to the start of
  phase 4.
- Until then: development and CI use a local or containerised PostgreSQL
  only. No clinic data leaves its current location.

## D4. Multi-clinic model: one database per customer, clinic_id per site

- Decided: 2026-12-18, by BRASS.
- Decision: each customer gets its own database. A customer with several
  sites has a `clinic_id` column on its tables, enforced by row-level
  security on PostgreSQL and by BrassDB query helpers on SQLite (phase
  5).

## D3 outcome. PostgreSQL on a server at the clinic

- Decided: 2026-12-19, by BRASS (phase 4). Data stays in Burkina Faso;
  CAIMS moves from shinyapps.io to Shiny Server at the clinic. Rehearsal
  on the owner’s PC accepted on 2026-12-19. Cutover date: not yet set.

## D5. How clinic scoping is enforced (phase 5)

- Decided: 2026-12-19, in phase 5, within D4.
- Row-level security policy `brass_clinic` on every site table, reading
  the setting `brass.clinic_id`. It fails closed: no clinic set, no
  rows, and an insert without a clinic is refused.
- The app connects with a login that does not own the tables (CAIMS:
  `caims_app`). Owners and superusers bypass the policy by design:
  migrations and restores run as the owner.
- Backups and consolidated reports need every clinic’s rows, so the
  backup and report logins get `BYPASSRLS` (`caims_backup`,
  `caims_report`), and
  [`brass_backup()`](https://brassbe1982.github.io/BrassDB/reference/brass_backup.md)
  runs `pg_dump` as `backup_user`.
- On SQLite there is no row-level security: the column is added and the
  app filters by
  [`brass_clinic_id()`](https://brassbe1982.github.io/BrassDB/reference/brass_with_clinic.md).
  Multi-site customers run on PostgreSQL.
- CAIMS: 93 tables scoped; the shared tables (users, roles, settings,
  chart of accounts, catalogues, insurers, suppliers, corporate clients,
  logs) are listed in CAIMS `config/clinic_scope.R`.

## D6. Phase 6 (analytics) not started: no trigger met

- Recorded: 2026-12-19. The plan starts phase 6 only when a dashboard
  query exceeds 2 s at the 95th percentile on PostgreSQL, a table passes
  about 5 million rows, or consolidated reporting across clinics is
  required.
- Measured: p99 below 45 ms at 250 virtual users (phase 4 load test);
  the largest CAIMS table holds a few hundred rows; the first clinic has
  one site. None is met, so DuckDB stays a suggested package, unused.
- Re-check at each new customer site and every six months of production
  data.
- Superseded 2026-12-19 by D11-D14: the owner asked for analytics in the
  one pack, so phase 8 built it (BrassDB 0.8.0:
  [`brass_analytics()`](https://brassbe1982.github.io/BrassDB/reference/brass_analytics_setup.md),
  Parquet extracts on DuckDB, PostgreSQL report pool as fallback) before
  any trigger was met. 0.12.0 carries deletions into the extracts and
  checks them against their tables
  ([`brass_analytics_check()`](https://brassbe1982.github.io/BrassDB/reference/brass_analytics_setup.md)).

## Standing rules (from the plan)

- Development uses the simulated fixture
  `tests/fixtures/caims_test_fixture.db` only. No live clinic database
  is opened.
- `config/.caims_secret` in CAIMS is never opened.
- `sources\caims-frontier` is never edited in place. CAIMS work happens
  on a git branch or a copy.
- No deploys to shinyapps.io; the deployed app folder is not touched.
- No engine source is forked or vendored before phase 7 and a recorded
  fork gate.
- Functions use the `brass_` prefix (CAIMS already defines `db_*`
  helpers).

## D7. Fork gates checked for 1.0 (phase 7): no fork

- Recorded: 2026-12-19. Each dependency was checked against its gate in
  the plan’s “Differentiation roadmap for each dependency”. None is met,
  so every dependency stays an unmodified import and BrassDB has no
  compiled code.

| Dependency | Gate | Evidence | Result |
|----|----|----|----|
| RPostgres 1.5.0 | A needed capability its public functions cannot reach, shown by a benchmark | LISTEN/NOTIFY (`postgresWaitForNotify()`), COPY (`dbWriteTable()`), statement timeouts and interrupts are all public. Pooled queries take 0.7-0.8 ms; PostgreSQL p99 under 45 ms at 250 virtual users (phase 4). | Not met |
| RSQLite 3.54.1 | A customer requires offline operation | the first clinic runs on a server at the clinic (D3 outcome); no offline requirement. | Not met |
| duckdb 2.0.1 | A function that must run inside DuckDB | Used since 0.8.0 through its public R API only (extracts, views, `COPY ... TO parquet`, settings such as `allowed_directories` and `lock_configuration` for the assistant’s reader in 0.11.3). Nothing needs code inside DuckDB. | Not met |
| pool 1.0.5 | Wrapping pool cannot deliver backpressure or the metrics | BrassDB wraps it with a bounded checkout wait (`checkout_timeout`, classed `brassdb_pool_exhausted`), per-pool metrics ([`brass_metrics()`](https://brassbe1982.github.io/BrassDB/reference/brass_metrics.md)) and a private `later` loop; all delivered on top of the public API. | Not met |
| DBI 1.4.0 | Never forked | BrassDB stays DBI-compliant. | \- |

- Re-check: at each new customer, when a gate’s trigger appears, and
  before 1.0.
- Re-checked 2026-12-21 for 0.12.0: still no fork. COPY bulk loading was
  built on RPostgres’ public `dbAppendTable(copy = TRUE)`
  ([`brass_bulk_insert()`](https://brassbe1982.github.io/BrassDB/reference/brass_bulk_insert.md),
  about 230,000 rows a second against 52,000 for multi-row INSERT,
  `bench/bulk_insert.csv`); under row-level security PostgreSQL refuses
  COPY FROM, so those tables fall back to INSERT in chunks. Offline
  operation (RSQLite gate) has no customer yet, so change sets for
  offline sync are not built. The DuckDB PostgreSQL extension (“Quack”
  in the plan, scanning PostgreSQL from DuckDB without R in between) was
  not evaluated: extracts through R meet the measured needs (D14), and
  it would need an extension download at run time, which the offline
  pack avoids. Re-evaluate when an extract refresh takes too long.

## D8. Package name and CRAN readiness (phase 7)

- Checked: 2026-12-19. “BrassDB” is not on CRAN, current or archived
  (cloud.r-project.org: no package page, no archive folder); the only
  similar name is the unrelated “brassica”.
- Submission to CRAN needs the owner’s approval and follows the single
  push to GitHub (development plan; owner’s instruction to keep the
  repository local until the end).

## D9. Open-core split at 1.0: everything stays in the MIT package

- Decided: 2026-12-19, by BRASS (phase 7).
- Decision: all current features stay in BrassDB (MIT), including clinic
  scoping, the document store and background jobs. BrassDB.enterprise is
  still created only when the first closed feature exists (D2);
  candidates are later features such as the pool governor and monitoring
  dashboards.
- Why: one package to maintain until a customer needs a closed feature;
  a feature can move to the enterprise package later only if it was
  never published under MIT, so new closed features are kept out of this
  repository.

## D10. Phase 8 order: one pack and scale first

- Decided: 2026-12-19, by BRASS (decision card in the assessment
  thread).
- Context: the assessment of 0.6.0 against the architecture
  specification found the layer sound but scale unproven (250 virtual
  users), PostgreSQL writes serialized by the compatibility lock, one R
  process per app under Shiny Server open source, no analytics path, and
  a hand-installed server. BRASS asked that BrassDB ship with each
  platform as one pack and cover storage, retrieval and analytics.
- Decision: 0.7.0 builds native writes, workload budgets, the
  multi-process runtime and the install pack; 0.8.0 adds the outbox,
  live reactives and analytics (DuckDB). CAIMS stays frozen until after
  its 1 January 2027 go-live.

## D11. Write ordering on PostgreSQL: opt-in native mode

- Decided: 2026-12-19, phase 8.
- `write_lock = "database"` stays the default on `sqlite_compat` pools,
  because CAIMS and other SQLite-born apps number records with
  `MAX() + 1`. `write_lock = "none"` is opt-in per app once
  [`brass_scan_serial_patterns()`](https://brassbe1982.github.io/BrassDB/reference/brass_scan_serial_patterns.md)
  hits are replaced by
  [`brass_next_number()`](https://brassbe1982.github.io/BrassDB/reference/brass_next_number.md)
  or
  [`brass_lock()`](https://brassbe1982.github.io/BrassDB/reference/brass_lock.md).
  Plain PostgreSQL pools never took the lock.
- [`brass_next_number()`](https://brassbe1982.github.io/BrassDB/reference/brass_next_number.md)
  uses a counter row, not a PostgreSQL sequence: sequences leave gaps on
  rollback, and invoice numbering must be gap-free.

## D12. Multi-process serving without Shiny Server Pro

- Decided: 2026-12-19, phase 8.
- Shiny Server open source runs one R process per app; several processes
  per app is a Pro feature. Packs instead run N plain
  [`shiny::runApp()`](https://rdrr.io/pkg/shiny/man/runApp.html)
  processes behind nginx (open source) with a sticky cookie hashed by
  `hash ... consistent`, so a Shiny session and its uploads and
  downloads stay on one process. No licence cost, the same layout on
  Docker and systemd.

## D13. One pack, two targets

- Decided: 2026-12-19, phase 8.
- [`brass_pack()`](https://brassbe1982.github.io/BrassDB/reference/brass_pack.md)
  writes one folder per platform release with a Docker Compose target
  and a native systemd target. Docker is the default for repeatable
  customer servers and offline installs (images saved to `images.tar`);
  native suits a server already run with systemd, such as the phase 5
  clinic server design. Secrets are generated on the server at install
  time and never enter a pack.

## D14. Analytics extracts go through R, into Parquet

- Decided: 2026-12-19, phase 8.
- DuckDB’s postgres_scanner extension would read PostgreSQL directly,
  but it is downloaded at run time, and a clinic server is offline.
  Extracts are pulled through R in chunks and written as Parquet with
  the duckdb package alone, which installs from the pack’s local
  repository. Reports read extracts that may be minutes old;
  [`brass_analytics_freshness()`](https://brassbe1982.github.io/BrassDB/reference/brass_analytics_setup.md)
  says how old, and anything that must be exact to the second stays on
  PostgreSQL.

## D15. The outbox delivers at least once

- Decided: 2026-12-19, phase 8.
- Exactly once would need the receiving system to take part in the
  transaction. An event is marked done after its handler returns, so a
  crash between the two runs the handler again. Handlers must tolerate a
  repeat, using the event id or key.

## D16. Live refresh runs on a private later loop

- Decided: 2026-12-19, phase 8.
- The listener checks for notifications on a child of the global `later`
  loop, as pools did in phase 3, so
  [`shiny::testServer()`](https://rdrr.io/pkg/shiny/man/testServer.html)
  and scripts that wait on the global loop do not hang.

## D17. The audit chain is sealed after commit, not in the transaction

- Decided: 2026-12-19, phase 8.
- Chaining each row as it is written needs the previous row’s hash, so
  every audited transaction would wait for the one before: the global
  write lock that 0.7.0 removed. A sealer instead chains committed rows
  in order, every minute, and records the chain head inside and outside
  the database. Rows are unprotected only until the next seal; the app
  login cannot update or delete audit rows meanwhile.

## D18. The operations cockpit is the first BrassDB.enterprise feature

- Decided: 2026-12-19, phase 8 (follows D2 and D9).
- `BrassDB.enterprise` 0.1.0 is a separate, proprietary package that
  depends on MIT BrassDB. It holds the cockpit only; everything a
  platform needs to run correctly stays in BrassDB. The cockpit reads
  what BrassDB already records (doctor, heartbeats, metrics, jobs,
  outbox, extracts, audit chain).

## D19. BrassDB’s own tables are site-scoped on request, with an all-sites setting for service code

- Decided: 2026-12-20, release 0.10.0. The owner asked for the
  documents, jobs and events of each site to be kept apart.
- [`brass_core_scope()`](https://brassbe1982.github.io/BrassDB/reference/brass_core_scope.md)
  is a call a platform makes in a migration, not a change to the setup
  functions: an existing platform keeps working until it adds the
  migration. The kit calls it.
- The clinic column of these tables stays nullable, and the policy
  compares with `IS NOT DISTINCT FROM`: a connection with no clinic
  reads and writes only rows with no clinic. System jobs and events need
  such rows.
- Workers must see every site: the job worker, the outbox dispatcher,
  the nightly document check. They set `brass.clinic_all` for one
  transaction
  ([`brass_with_all_clinics()`](https://brassbe1982.github.io/BrassDB/reference/brass_core_scope.md)),
  and each handler still runs in the clinic of its job or event. A
  separate worker login with `BYPASSRLS` was the other option; it needs
  new roles in every pack and cannot be tested without a Linux server,
  so it was left for later.
- The setting has the same strength as `brass.clinic_id`, which the app
  login already sets for itself: row-level security here guards against
  mistakes in application code, not against someone who can run their
  own SQL with the app login.
- Found on the way: purging a document removed its file when no row of
  the *visible* clinic still used it. With scoping, another clinic’s
  document could share that file. The count is now made across clinics.

## D20. The assistant depends on querychat and runs its SQL under BrassDB’s rules

- Decided: 2026-12-20, release 0.11.0. The owner approved the plan
  “BrassDB querychat upgrade plan” (option A, both releases).
- BrassDB uses querychat as a suggested dependency and supplies a
  governed `DataSource`; it does not copy querychat’s code. querychat
  moves fast and a copy would fall behind.
- querychat’s own check reads only the first word of a statement.
  BrassDB adds three locks of its own: a statement check (one SELECT,
  listed tables only, no setting-changing or file functions), a
  read-only transaction or `PRAGMA query_only`, and on PostgreSQL a role
  that can only read the listed tables. The check refuses `set_config()`
  because the clinic of row-level security is a setting.
- Privacy is on by default: the model gets structure, never rows. Health
  data must not leave a site because someone typed a question; sending
  rows is switched on per platform (and, with BrassDB.enterprise, per
  role).
- The default model is Posit AI’s free trial (`chat_posit()`), chosen by
  the owner; the paid providers and local models stay one setting away.
  No provider is hard-wired.
- Tests never call a model: they call the tools as the model would.

## Fork gates

None opened (D7). See the plan’s “Differentiation roadmap for each
dependency”.

## D21. Recovery to a point in time is a pack option, nightly backups stay the default

- Recorded: 2026-12-21 (0.12.0). `brass_pack(pitr = TRUE)` archives the
  database log compressed, takes a base backup every `base_backup_days`
  days, keeps `base_keep` of them with the log they need and prunes the
  rest, and gives both targets a `restore.sh "<UTC time>" | latest`
  script. Proven in Docker (bench/pitr_docker_0120.csv) and on a local
  PostgreSQL 16 cluster; the systemd target was not run end to end (no
  systemd in the build container).
- Off by default until the owner sets the clinic’s recovery point
  objective: with it off, recovery is to the newest nightly backup (up
  to a day of work lost). Turning it on costs disk for the log (small
  when idle, compressed) and one base backup per period.
- 0.11.2’s archiving (16 MB a minute, never pruned, nothing to replay it
  with) was removed in 0.11.3; this replaces it with a complete chain.
- Document files are copied every night (new files only, they never
  change); analytics extracts are not backed up because
  `brass_analytics_refresh(full = TRUE)` rebuilds them from the
  database. `recovery/offsite.sh` writes an AES-256 encrypted copy for
  another disk; its key stays in `/etc/<app>/offsite.key` and must be
  kept elsewhere too.
