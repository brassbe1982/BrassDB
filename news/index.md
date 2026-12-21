# Changelog

## BrassDB 0.12.5

Fixes found by the first checks on GitHub Actions and on Windows, before
the first CRAN submission.

- [`brass_connect()`](https://brassbe1982.github.io/BrassDB/reference/brass_connect.md)
  and
  [`brass_pool_for()`](https://brassbe1982.github.io/BrassDB/reference/brass_pool_for.md)
  give a SQLite file the same pool whether or not the file exists yet.
  On Windows,
  [`normalizePath()`](https://rdrr.io/r/base/normalizePath.html) expands
  short folder names such as `RUNNER~1` only for paths that exist, so
  the first call before the file was created opened a second pool on the
  same file: “database is locked”, and a helper inside a transaction did
  not get the transaction’s connection. On Windows the pool name also
  ignores letter case, so `CaseTest.db` and `casetest.db` share one
  pool.
- Tests: the dialect test compares with the database’s own today
  (SQLite’s is in UTC) instead of the computer’s local date; the
  generated platform’s test skips without the ‘brand.yml’ package; the
  shell syntax check of the pack scripts runs only on Unix.
- GitHub Actions starts the PostgreSQL server at the same major version
  as the runner’s `pg_dump`.

## BrassDB 0.12.4

First release for CRAN.

- Every exported function now has a runnable example. Examples use a
  temporary SQLite database; the few that need PostgreSQL run only when
  `BRASSDB_PG_HOST` is set, and the ones that build an install pack or
  ask a language model run only in an interactive session.
- Development scripts that read another application’s source, and the
  inventories they produced, were removed from the repository. The
  package itself is unchanged.
- A GitHub Actions workflow builds the pkgdown reference site.

## BrassDB 0.12.3

- The pack’s `install.R` names its package folder as `file:///C:/...` on
  Windows (it was `file://C:\...`, which R reads as a network path), so
  the installer and its test also run on a Windows build machine. Linux
  servers were not affected.

## BrassDB 0.12.2

Two pack fixes found by running both install targets end to end with a
platform that signs in with BrassDB.enterprise and uses BRASS’s bslib
frontier build (bench/systemd_pack_0122.csv).

- The pack’s `install.R` installs a CRAN package that needs one of your
  own packages (shiny needs the bslib fork) as soon as that package is
  in, before the next of your own packages. Before, BrassDB.enterprise
  came before shiny and the install stopped, in the Docker image and on
  a native server.
- Native (systemd) target: nginx serves the app as `default_server` and
  `install.sh` / `upgrade.sh` remove the link to Ubuntu’s own default
  site, which otherwise answered requests by IP address with “Welcome to
  nginx”. `install.sh` now ends by checking the app through nginx.
- The systemd target ran end to end on a clean Ubuntu 24.04 (r-base
  4.3.3, PostgreSQL 16): install, first administrator, sign-in with an
  authenticator code, services after a restart, backups.

## BrassDB 0.12.1

Release C of the gap review of 21 December 2026, BrassDB’s side:
platforms made with
[`brass_new_platform()`](https://brassbe1982.github.io/BrassDB/reference/brass_new_platform.md)
sign in with BrassDB.enterprise.

- `brass_new_platform(enterprise = NA)`: when BrassDB.enterprise is
  installed (or `enterprise = TRUE`), the platform signs people in with
  it. The sign-in screen covers the page until someone has signed in,
  and the modules start only then; the session survives a page reload; a
  person sees the Users, Audit log, Retention and Operations screens
  only with their permission; the worker runs the operations runner that
  feeds the cockpit and sends alerts (webhook, e-mail, or a file);
  `migrations/0006_enterprise.R` sets up the tables, the app login’s
  rights and five starting roles; `admin.R create-admin <name>` makes
  the first administrator. Checked in a browser: sign-in, password
  change, reload, sign-out, French and English.
- Without BrassDB.enterprise the placeholder no longer trusts whoever
  opens the page on a server: on PostgreSQL it needs a signing-in
  reverse proxy named by `PLATFORM_TRUSTED_USER_HEADER`, else it refuses
  everyone.
- Packs make `BRASSDB_SECRET_KEY` (the key that encrypts authenticator
  secrets) at install, and add it on upgrade to packs made before;
  rotation leaves it alone. `PACK.md` says to keep a copy with the
  off-site key.
- [`brass_pack()`](https://brassbe1982.github.io/BrassDB/reference/brass_pack.md)
  installs your own packages after those they need (BrassDB before
  BrassDB.enterprise), whatever order they were given in.
- The Docker image and the systemd prerequisites include
  `libsodium-dev`, which the password hashing of BrassDB.enterprise (the
  `sodium` package) needs to build. Found by building the Docker pack of
  a platform with sign-in.
- `deploy/pack.R` of a platform with sign-in adds BrassDB.enterprise,
  sodium and qrcode, and stops when the BrassDB.enterprise tarball is
  missing.

## BrassDB 0.12.0

Release B of the gap review of 21 December 2026: recovery, backups and
operations.

### Recovery and backups

- `brass_pack(pitr = TRUE)`: recovery to a point in time on both
  targets. The database archives its log compressed to
  `/var/backups/<app>/wal`, a base backup is taken every
  `base_backup_days` days (default 7), the newest `base_keep`
  (default 2) are kept with the log they need and older files are
  pruned, so the archive cannot fill the disk. `docker/restore.sh` and
  `systemd/restore.sh` take a UTC time, or `latest` after a crash; the
  data as it was is kept aside, and a new base backup is taken at the
  end. Tested in Docker: rows deleted after the chosen second came back,
  and after a killed database nothing written to disk was lost. Off by
  default (D21).
- The nightly backup also copies new document files
  (`/var/backups/<app>/documents`). `recovery/offsite.sh <folder>`
  writes an AES-256 encrypted copy of the newest backups for another
  disk.
- [`brass_doctor()`](https://brassbe1982.github.io/BrassDB/reference/brass_doctor.md)
  judges the nightly database backup apart from the log archive and the
  document copy, and reports base backups (`base_backup`) and how far
  back a restore can go.

### Packs

- TLS on the Docker target too: with `tls_cert` and `tls_key`, nginx in
  the container listens with TLS, the files are mounted read-only.
- Container logs rotate (5 files of 10 MB per service); the database
  container gets 256 MB of shared memory for parallel queries.
- `pg_settings` sets PostgreSQL settings (`-c` options in Docker, a
  `conf.d` file natively);
  `brass_pg_settings(memory_gb, max_connections)` gives starting values.
- `rotate-passwords.sh` on both targets: new passwords for every
  database login, then a rolling restart. The database service is left
  untouched.
- Docker upgrades recreate the database, backup or nginx service only
  when its settings changed in the new pack.
- The platform template has a migration `0005_brassdb_0_12.R`. Platforms
  made with an older BrassDB: copy it into their `migrations/` folder.

### Data

- [`brass_bulk_insert()`](https://brassbe1982.github.io/BrassDB/reference/brass_bulk_insert.md)
  loads a data frame in one transaction with COPY on PostgreSQL (about
  230,000 rows a second, 4 times multi-row INSERT and 650 times row by
  row, `bench/bulk_insert.csv`), and with INSERT in chunks on tables
  under row-level security, where PostgreSQL refuses COPY.
- A connection lost under a query (server restart, network cut, killed
  backend) is classed `brassdb_connection`, not `brassdb_sql`, and a
  read is tried once more on a new connection. Writes are never retried.
- Incremental analytics refreshes drop rows that were deleted in the
  database (`deletes = FALSE` skips that for append-only tables).
  [`brass_analytics_check()`](https://brassbe1982.github.io/BrassDB/reference/brass_analytics_setup.md)
  compares extracts with their tables; the doctor runs its count part
  (`extract_rows`).

### Jobs

- `brass_job_progress(fraction, message)` inside a job records progress
  and a heartbeat;
  [`brass_job_status()`](https://brassbe1982.github.io/BrassDB/reference/brass_job_submit.md)
  shows them.
- [`brass_job_cancel()`](https://brassbe1982.github.io/BrassDB/reference/brass_job_submit.md)
  also stops a running job: the job sees it at its next
  [`brass_job_progress()`](https://brassbe1982.github.io/BrassDB/reference/brass_job_progress.md)
  call and ends as `cancelled`.
- [`brass_job_recover()`](https://brassbe1982.github.io/BrassDB/reference/brass_job_worker.md)
  no longer re-queues a long job whose worker is alive: on PostgreSQL
  each running job holds an advisory lock, on SQLite the worker’s
  process is checked. Stale is judged from the last heartbeat.
- The new columns are added on first use where the login may alter the
  table, or by
  [`brass_job_setup()`](https://brassbe1982.github.io/BrassDB/reference/brass_job_setup.md).

### Audit

- Audit rows record the pool’s clinic (`clinic_id`) when the audit table
  has that column.
  [`brass_audit_setup()`](https://brassbe1982.github.io/BrassDB/reference/brass_audit_setup.md)
  adds it to existing tables, with an index on `(clinic_id, timestamp)`;
  sealed hash chains still verify.
- Document stores, reads, deletes, purges and refusals by the access
  rule are audited (`document_stored`, `document_read`,
  `document_deleted`, `document_purged`, `document_refused`).

## BrassDB 0.11.3

Fixes from the gap review of 21 December 2026.

- The assistant’s SQL check could be passed with statements that the
  database reads differently from the check. Three are now closed, with
  tests on every engine:
  - A table named with its schema or database (`clinic.visits`,
    `"main".visits`, `memory.main.visits`) reached past the views that
    hide columns and filter clinics. Such names are refused on every
    engine; the check reads the connection’s schemas
    (`brass_chat_check_sql(schemas =)`).
  - SQLite ends a comment at the first `*/`, the check assumed comments
    nest: `SELECT * /* /* */ FROM other_table /* */` read any table. The
    check now reads comments the way each engine does and returns the
    statement without them, and that is the text that runs.
  - On DuckDB extracts, a file named as text or as a quoted name
    (`FROM '/path/visits.parquet'`) read every clinic, hidden columns,
    other extracts and any file the process could read. Such names are
    refused, and the assistant now has its own DuckDB reader that can
    open no file but the extracts, loads no extension and cannot change
    its settings. The platform’s own
    [`brass_analytics()`](https://brassbe1982.github.io/BrassDB/reference/brass_analytics_setup.md)
    reader is unchanged.
  - Escape strings (`E'...'`), whose end the check cannot place, are
    refused; on PostgreSQL the assistant’s transaction sets
    `standard_conforming_strings = on`. SQLite `pragma_*` table
    functions, and `postgres_*`, `mysql_*`, `odbc_*` and `st_read` on
    DuckDB, are refused.
- The Docker pack no longer turns on database log archiving. It copied a
  16 MB file every minute into a volume nothing emptied, about 23 GB a
  day, and with no base backup the files could not be replayed. Recovery
  is to the newest nightly backup, as PACK.md now says in a “Backups and
  recovery” section, which also explains how to free the old `wal`
  volume after an upgrade. Point-in-time recovery comes with the
  recovery work of 0.12.0.
  [`brass_doctor()`](https://brassbe1982.github.io/BrassDB/reference/brass_doctor.md)
  says what each archive setting protects.
- CSV exports
  ([`brass_export()`](https://brassbe1982.github.io/BrassDB/reference/brass_export.md))
  put a `'` in front of a text cell that starts with `=`, `+`, `-` or
  `@`, so a spreadsheet shows it instead of running it as a formula.

## BrassDB 0.11.2

- The assistant tells the model how to get today’s date from the
  database (`date('now')` on SQLite, `CURRENT_DATE` on PostgreSQL and
  DuckDB) and the date it was started. On the owner’s PC the local model
  answered “Total des recettes par service ce mois-ci” with the right
  summary but for April 2023, a guessed month, so the table was empty.

## BrassDB 0.11.1

Found by the first install on the owner’s Windows PC:

- The assistant needs S7 1.0.0 or later: shinychat 0.5 does not load
  with S7 0.2 (“Can’t find property @dispatch_args”). S7 is now a
  suggested package with that minimum,
  [`brass_chat()`](https://brassbe1982.github.io/BrassDB/reference/brass_chat.md)
  says so plainly, and
  [`brass_pack()`](https://brassbe1982.github.io/BrassDB/reference/brass_pack.md)
  ships S7 with an app that has the assistant.
- [`brass_chat_providers()`](https://brassbe1982.github.io/BrassDB/reference/brass_chat_client.md)
  no longer names model versions, which age: the paid providers are
  given as `"anthropic"`, `"openai"`, `"google_gemini"` (ellmer picks
  each provider’s current default model); `"provider/model"` still pins
  one. The Posit AI free trial is once per account, then paid.
- With privacy on, summaries work: totals, counts and averages per group
  go through the filter tool, and their result replaces the table on
  screen, never reaching the model. Before, the tool insisted on every
  column of the table, so a small local model (qwen3 4B) gave up on
  “Total des recettes par service ce mois-ci” after two refused tries.
  The instructions now tell the model to send the summary SELECT itself.

## BrassDB 0.11.0

The assistant: questions asked in plain language, answered with governed
SQL.

- `brass_chat(tables)` returns a ‘querychat’ assistant over a BrassDB
  pool. A user types a question, the language model writes SQL, BrassDB
  runs it and the result comes back as reactive
  [`df()`](https://rdrr.io/r/stats/Fdist.html), `sql()` and
  [`title()`](https://rdrr.io/r/graphics/title.html) values that drive
  the platform’s tables, charts and downloads. Every ‘querychat’ feature
  works on top of it: several related tables, the editable SQL panel,
  inline charts (ggsql), the `/handoff` export.
- The SQL runs under BrassDB’s rules, not querychat’s.
  [`brass_chat_check_sql()`](https://brassbe1982.github.io/BrassDB/reference/brass_chat_check_sql.md)
  refuses more than one statement, anything but SELECT/WITH/VALUES,
  writes inside a WITH, `SELECT ... INTO`, row locks, file-reading and
  setting-changing functions, the catalogues, and any table not listed.
  The statement then runs in a read-only transaction (PostgreSQL) or
  under `PRAGMA query_only` (SQLite), on PostgreSQL under a role that
  can only read the listed tables (`brass_chat_setup(role = )`), on the
  `report` workload pool when there is one, with a statement timeout and
  a row cap.
- Clinic scoping applies to generated SQL: row-level security on
  PostgreSQL; filtered views on SQLite and on DuckDB extracts.
  `brass_chat_server(qc, actor, clinic_id)` passes the signed-in user
  and clinic to every statement.
- `hide_columns` removes columns from what the assistant can see or
  return.
- Privacy is on by default: the model sees table structure and the
  question, never the rows. No value ranges or category lists in the
  schema unless declared in the data dictionary, only the filter tool,
  error messages without quoted values. `privacy = FALSE` adds the
  `query` and `visualize` tools, which send results (or a picture of a
  chart) to the model. File attachments and stored conversation history
  are off by default (a clinic computer is shared).
- `engine = "analytics"` (or `"auto"`) runs the assistant on the DuckDB
  extracts of
  [`brass_analytics_setup()`](https://brassbe1982.github.io/BrassDB/reference/brass_analytics_setup.md),
  away from the transactional database.
- `brass_chat_log` records every statement: user, clinic, question, SQL,
  rows, time, outcome;
  [`brass_chat_history()`](https://brassbe1982.github.io/BrassDB/reference/brass_chat_history.md)
  reads it. Statements are also written to the audit log when the
  platform has one.
- Context:
  [`brass_chat_dictionary()`](https://brassbe1982.github.io/BrassDB/reference/brass_chat_dictionary.md)
  drafts the data dictionary from the database (types, keys, foreign
  keys as joins, PostgreSQL comments);
  [`brass_chat_greeting()`](https://brassbe1982.github.io/BrassDB/reference/brass_chat_greeting.md)
  writes a French or English greeting without a model call, or reads a
  stored one; `language = "fr"` makes the assistant answer in French.
- Models:
  [`brass_chat_client()`](https://brassbe1982.github.io/BrassDB/reference/brass_chat_client.md)
  reads `BRASSDB_CHAT_CLIENT`, by default `"posit"`, Posit AI’s free
  trial
  ([`ellmer::chat_posit()`](https://ellmer.tidyverse.org/reference/chat_posit.html)).
  [`brass_chat_providers()`](https://brassbe1982.github.io/BrassDB/reference/brass_chat_client.md)
  lists the paid providers and local models that can replace it.
  [`brass_chat_status()`](https://brassbe1982.github.io/BrassDB/reference/brass_chat_status.md)
  (also in
  [`brass_doctor()`](https://brassbe1982.github.io/BrassDB/reference/brass_doctor.md))
  checks the setting, the credential, the role and the failure rate;
  [`brass_chat_ping()`](https://brassbe1982.github.io/BrassDB/reference/brass_chat_status.md)
  asks the model for one word.
- Platform kit:
  [`brass_new_platform()`](https://brassbe1982.github.io/BrassDB/reference/brass_new_platform.md)
  platforms have an “Ask the data” page, off until
  `PLATFORM_ASSISTANT=on`, and a migration that creates the log and the
  read-only role. The pack’s roles script creates that role
  (`<app>_ask`, no login) and gives it to the app’s login; an owner
  login without the right to create roles leaves it alone and says so.
  `brass_chat(clinic_id = )` scopes statements made outside a Shiny
  session.
  [`brass_pack()`](https://brassbe1982.github.io/BrassDB/reference/brass_pack.md)
  adds querychat (and ggsql when the app draws charts) to the pack of an
  app that calls
  [`brass_chat()`](https://brassbe1982.github.io/BrassDB/reference/brass_chat.md).
- New vignette: “Ask your data”.

## BrassDB 0.10.1

Found by the first install rehearsals on Linux (Ubuntu 24.04 in WSL,
native and Docker targets):

- A pack that carries a fork of bslib could not install. shiny needs
  bslib, and the pack installed the CRAN packages before the local ones,
  so shiny failed and the install stopped. The pack’s `install.R` now
  installs what it can, then the local packages, then the CRAN packages
  that waited for them.
- A platform whose theme reads `_brand.yml` did not start on the server:
  the ‘brand.yml’ package, which bslib only suggests, was not in the
  pack.
  [`brass_pack()`](https://brassbe1982.github.io/BrassDB/reference/brass_pack.md)
  adds it when the app has a brand file, and the kit’s `deploy/pack.R`
  lists it.
- Native install: the worker service was enabled but not started until
  the next boot. It is now started. The install waits for every app
  process to answer and stops with that process’s log when one does not;
  before, it slept 20 seconds and went on. It takes a first backup, so
  [`brass_doctor()`](https://brassbe1982.github.io/BrassDB/reference/brass_doctor.md)
  no longer fails a fresh install for having none.
- On a port other than 80 or 443 the app opened but stayed dead: nginx
  passed the host name without its port, and Shiny refuses a live
  connection whose origin differs from the host it sees. nginx now
  passes the host as the browser sent it. The native upgrade also
  installs the new pack’s nginx configuration, which it did not do
  before.
- Docker target: the install waits for every app process to be healthy
  before the final check (on a slow server the check ran too early and
  failed); upgrade and rollback move the worker to the release’s image,
  which stayed on the old one; the worker no longer shows as unhealthy.
- [`brass_doctor()`](https://brassbe1982.github.io/BrassDB/reference/brass_doctor.md)
  warns when many more processes sent a heartbeat than expected:
  processes that start and die in a loop.

## BrassDB 0.10.0

The platform kit follows the BRASS engineering standard, BrassDB’s own
tables can be kept apart per site, and packs no longer ship the wrong
bslib.

- Platform kit.
  [`brass_new_platform()`](https://brassbe1982.github.io/BrassDB/reference/brass_new_platform.md)
  now writes a platform on the frontier theme and app shell (from a
  `_brand.yml`, with dark mode, sprite icons and a strict content
  security policy), in French and English from one text table
  (`R/i18n.R`), with times stored in UTC and shown in the platform’s
  time zone, and with the rules and the SQL in service files
  (`R/svc_*.R`) apart from the modules. The page of each language is
  rendered once and then served from memory. `precompile.R` compiles the
  stylesheet at build time, and the theme is lean. With BRASS’s bslib
  frontier build installed,
  [`brass_new_platform()`](https://brassbe1982.github.io/BrassDB/reference/brass_new_platform.md)
  also writes `checks/` and compiles the stylesheet (`frontier = FALSE`
  skips both). With bslib from CRAN the platform opens as a plain navbar
  page. Before, the kit wrote `page_navbar()` with a plain Bootstrap
  theme, English only, with local-time timestamps. Files are written
  with LF line endings on every platform.
- Site scoping of BrassDB’s own tables.
  [`brass_core_scope()`](https://brassbe1982.github.io/BrassDB/reference/brass_core_scope.md)
  puts `brass_documents`, `brass_jobs` and `brass_outbox` under
  row-level security on PostgreSQL: a login that does not own the tables
  sees and changes only the rows of its clinic. Rows with no clinic stay
  possible for system work.
  [`brass_with_all_clinics()`](https://brassbe1982.github.io/BrassDB/reference/brass_core_scope.md)
  lets service code work across clinics for one transaction. BrassDB’s
  workers use it: the job worker and the outbox dispatcher claim work of
  every clinic and run each handler in the clinic of its job or event;
  [`brass_document_reconcile()`](https://brassbe1982.github.io/BrassDB/reference/brass_document_reconcile.md)
  checks the whole store; purging a document counts the documents of
  every clinic that share its file before the file is removed;
  [`brass_outbox_status()`](https://brassbe1982.github.io/BrassDB/reference/brass_emit.md),
  [`brass_outbox_retry()`](https://brassbe1982.github.io/BrassDB/reference/brass_emit.md)
  and
  [`brass_outbox_prune()`](https://brassbe1982.github.io/BrassDB/reference/brass_emit.md)
  cover every clinic. The kit’s migrations call
  [`brass_core_scope()`](https://brassbe1982.github.io/BrassDB/reference/brass_core_scope.md).
  An existing platform adds it in a new migration. Nothing changes for a
  platform that does not call it, or on SQLite. See DECISIONS.md, D19.
- Packs and tarballs. `brass_pack(local_packages = )` now defaults to
  [`brass_pack_local_packages()`](https://brassbe1982.github.io/BrassDB/reference/brass_pack_local_packages.md),
  which reads the option `brassdb.local_packages` or
  `BRASSDB_LOCAL_PACKAGES` (files or folders, separated by `;`; the
  highest version of each package wins), so a build machine names its
  tarballs once.
  [`brass_pack()`](https://brassbe1982.github.io/BrassDB/reference/brass_pack.md)
  refuses an app that uses the frontier build of bslib when no bslib
  tarball is given, and warns about any package installed in a newer
  version than CRAN’s.
- nginx in a pack: browsers keep the versioned static files of R
  packages for an hour and content-named files (the precompiled theme)
  for good, text is compressed, per-session files are never cached, and
  every response carries `X-Content-Type-Options`. With TLS: HTTP/2,
  HSTS, a session cache and a `Secure` routing cookie.
- A pack no longer copies `checks/.login` (the test sign-in of the
  accessibility sweep) or `checks/out/` (its screenshots and results).
- `brass_pack(max_per_process = )` passes the per-process connection cap
  to
  [`brass_pool_budget()`](https://brassbe1982.github.io/BrassDB/reference/brass_pool_budget.md),
  whose summary now says why a process is capped: an R process runs one
  query at a time, so a larger pool would stay idle.

Tested on Windows with R 4.6.2: SQLite, and PostgreSQL 17. The pack’s
install, upgrade and rollback scripts and the new nginx settings have
not been run on a Linux server.

## BrassDB 0.9.2

- [`brass_pack()`](https://brassbe1982.github.io/BrassDB/reference/brass_pack.md)
  works on Windows. It stopped with “Invalid back reference” because a
  Windows path was used as a regular expression.
- Every file of a pack is written with LF line endings, also when the
  pack is built on Windows. Before, the shell scripts of such a pack had
  CRLF endings and a Linux server refused to run them. `.gitattributes`
  keeps the template scripts LF on checkout.
- `PACK.md` says to run `chmod +x docker/*.sh systemd/*.sh` on the
  server for a pack built or copied on Windows, which keeps no
  executable bit.

## BrassDB 0.9.1

- [`brass_backup()`](https://brassbe1982.github.io/BrassDB/reference/brass_backup.md):
  the row counts in the manifest now describe the backup itself. On
  PostgreSQL they are read in the snapshot `pg_dump` exports from
  (`pg_dump --snapshot`); on SQLite they are read in the copy. Before,
  they were counted in the live database after the dump, so a backup
  taken while the app was writing could be refused by
  [`brass_restore()`](https://brassbe1982.github.io/BrassDB/reference/brass_restore.md)
  with “Row counts after restore differ from the backup manifest”
  although the archive was sound. Found while building the restore drill
  of BrassDB.enterprise 0.2.0.

## BrassDB 0.9.0

Phase 8, part 3: the platform kit.

- `brass_new_platform(path, name, title)` writes a working Shiny
  platform with every BrassDB part already in use: pools with a report
  budget, migrations, an audit log with a hash chain, documents with an
  access rule and virus scanning, background jobs and exports, outbox
  events, live screens, DuckDB analytics, clinic scoping on PostgreSQL,
  a worker, its own tests and the script that builds its install pack.
  It runs at once on SQLite, and on PostgreSQL when the `BRASSDB_*`
  variables are set.
- Tamper-evident audit.
  [`brass_audit_chain_setup()`](https://brassbe1982.github.io/BrassDB/reference/brass_audit_chain_setup.md)
  adds a hash chain to the audit table;
  [`brass_audit_seal()`](https://brassbe1982.github.io/BrassDB/reference/brass_audit_chain_setup.md)
  (run by the worker) chains new rows in commit order, records the chain
  head in `brass_audit_anchor` and, optionally, in a file outside the
  database;
  [`brass_audit_verify()`](https://brassbe1982.github.io/BrassDB/reference/brass_audit_chain_setup.md)
  finds the first edited, deleted or rewritten row. Writes take no extra
  lock. With `app_role`, the app login loses `UPDATE` and `DELETE` on
  the audit table.
  [`brass_doctor()`](https://brassbe1982.github.io/BrassDB/reference/brass_doctor.md)
  verifies the chain.
- Document rules. `brass_document_policy(scan, access)`: a scan of every
  upload before it becomes a document
  ([`brass_scan_clamav()`](https://brassbe1982.github.io/BrassDB/reference/brass_scan_clamav.md)
  for ClamAV; a scanner that fails refuses the file), and an access rule
  checked before a document is opened or deleted.
- Exports as background jobs.
  `brass_export(sql, format = "csv" | "xlsx" | "parquet")` queues a job;
  [`brass_export_handler()`](https://brassbe1982.github.io/BrassDB/reference/brass_export.md)
  runs it on the report pool, as the user who asked and in their clinic,
  and saves the file in the document store;
  [`brass_export_result()`](https://brassbe1982.github.io/BrassDB/reference/brass_export.md)
  gives its document id. CSV files carry a byte order mark so Excel
  shows accents. Parquet is now an accepted document type.
- New vignette “Starting a new platform”.

## BrassDB 0.8.0

Phase 8, part 2: live data and analytics.

- Transactional outbox. `brass_emit(topic, payload, key)` records an
  event in the current transaction, so it exists only if the transaction
  commits.
  [`brass_outbox_worker()`](https://brassbe1982.github.io/BrassDB/reference/brass_emit.md)
  /
  [`brass_outbox_dispatch()`](https://brassbe1982.github.io/BrassDB/reference/brass_emit.md)
  deliver events to R handlers at least once, with backoff, dead letters
  after `max_attempts`, several workers side by side
  (`FOR UPDATE SKIP LOCKED`) and, on PostgreSQL, wake-up by
  `LISTEN/NOTIFY` instead of polling.
  [`brass_outbox_status()`](https://brassbe1982.github.io/BrassDB/reference/brass_emit.md),
  [`brass_outbox_retry()`](https://brassbe1982.github.io/BrassDB/reference/brass_emit.md),
  [`brass_outbox_prune()`](https://brassbe1982.github.io/BrassDB/reference/brass_emit.md).
- Live screens.
  [`brass_watch_table()`](https://brassbe1982.github.io/BrassDB/reference/brass_watch_table.md)
  installs a change trigger (PostgreSQL `NOTIFY`, SQLite change table).
  [`brass_live_query()`](https://brassbe1982.github.io/BrassDB/reference/brass_watch_table.md)
  is a Shiny reactive that re-runs when the table changes in any R
  process, debounced;
  [`brass_live()`](https://brassbe1982.github.io/BrassDB/reference/brass_watch_table.md),
  [`brass_notify()`](https://brassbe1982.github.io/BrassDB/reference/brass_watch_table.md)
  and
  [`brass_on_change()`](https://brassbe1982.github.io/BrassDB/reference/brass_watch_table.md)
  are the lower level pieces. One listening connection per R process
  serves every session.
- Analytics.
  [`brass_analytics_setup()`](https://brassbe1982.github.io/BrassDB/reference/brass_analytics_setup.md)
  and
  [`brass_analytics_refresh()`](https://brassbe1982.github.io/BrassDB/reference/brass_analytics_setup.md)
  copy chosen tables into Parquet extracts (full, then incremental by
  key and `updated_at`), replaced atomically.
  [`brass_analytics()`](https://brassbe1982.github.io/BrassDB/reference/brass_analytics_setup.md)
  runs DuckDB SQL on them with clinic scoping kept, and falls back to
  the report workload pool when extracts are missing.
  [`brass_analytics_freshness()`](https://brassbe1982.github.io/BrassDB/reference/brass_analytics_setup.md),
  [`brass_analytics_handler()`](https://brassbe1982.github.io/BrassDB/reference/brass_analytics_setup.md)
  (refresh from an outbox event or job). DuckDB is a suggested package;
  nothing changes for apps that do not use it.
- Packs: an app that calls
  [`brass_analytics()`](https://brassbe1982.github.io/BrassDB/reference/brass_analytics_setup.md)
  gets duckdb in its pack, and every app process shares one extracts
  folder (`BRASSDB_ANALYTICS_DIR`, a Docker volume or
  `/srv/<app>/analytics`). Your own packages now sit in
  `r-packages/local/`, installed after the CRAN ones and, in Docker, in
  their own image layer, so a new app or BrassDB release does not
  recompile duckdb or RPostgres. duckdb compiles on every core.
- [`brass_doctor()`](https://brassbe1982.github.io/BrassDB/reference/brass_doctor.md)
  also checks the outbox (pending lag, dead letters) and the analytics
  extracts (age).
- New vignette “Live data and analytics”.

## BrassDB 0.7.0

Phase 8, part 1: one pack and scale.

- Native PostgreSQL writes. `brass_config(write_lock = "none")` (or
  `BRASSDB_WRITE_LOCK`) drops the database-wide advisory lock that
  `sqlite_compat` pools take for SQLite-style code, so writers run side
  by side under PostgreSQL’s row locks. The default stays `"database"`
  on `sqlite_compat` pools, so nothing changes for an app until it opts
  in.
- `brass_lock(key)`: a lock on one key (an invoice series, a patient)
  for the rest of the transaction; other keys do not wait.
- `brass_next_number(series)`: gap-free numbers for invoices and
  receipts in table `brass_counters`, one row lock per series; a
  rolled-back transaction gives its number back. Replaces
  `MAX(number) + 1`.
- `brass_scan_serial_patterns(dir)`: lists code that relies on one
  writer at a time (`MAX() + 1`, `COUNT(*) + 1`, `last_insert_rowid()`,
  balances read then written) before an app moves to
  `write_lock = "none"`.
- Workload budgets.
  [`brass_workload_pools()`](https://brassbe1982.github.io/BrassDB/reference/brass_workload_pools.md)
  opens an interactive pool and one pool per workload
  (`"default@report"`, `"default@job"`) with their own `pool_max` and
  statement timeout; `brass_with_workload("report", ...)` routes every
  `brass_*()` call inside it, unchanged, to that pool.
- [`brass_pool_budget()`](https://brassbe1982.github.io/BrassDB/reference/brass_pool_budget.md):
  per-process budgets that fit N app processes, job workers and an admin
  reserve into `max_connections`.
- Cross-process health.
  [`brass_heartbeat()`](https://brassbe1982.github.io/BrassDB/reference/brass_heartbeat.md),
  [`brass_runtime_start()`](https://brassbe1982.github.io/BrassDB/reference/brass_heartbeat.md),
  [`brass_runtime_status()`](https://brassbe1982.github.io/BrassDB/reference/brass_heartbeat.md),
  [`brass_runtime_prune()`](https://brassbe1982.github.io/BrassDB/reference/brass_heartbeat.md):
  each R process writes its pools’ metrics to `brass_runtime`, so one
  call sees the whole server.
- [`brass_doctor()`](https://brassbe1982.github.io/BrassDB/reference/brass_doctor.md):
  one post-install check of connection, login privileges and row-level
  security, timeouts, connection budget, WAL archiving, newest backup,
  pending migrations, document store, stuck jobs and heartbeats.
- [`brass_pack()`](https://brassbe1982.github.io/BrassDB/reference/brass_pack.md):
  one offline install pack per platform release. It holds the app
  (without data or secrets), every R package as source in a local
  repository, and two install targets from the same files: Docker
  Compose (PostgreSQL, N app containers, nginx, backups, migrate and
  doctor tools, `build-images.sh` to save the images for an offline
  server) and native Ubuntu services (`<app>@<port>.service`, a target,
  nginx, a backup timer). Both put N R processes behind nginx with
  sticky sessions (a cookie hash, no Shiny Server Pro needed), generate
  passwords on the server, create owner, app and backup logins, run
  migrations, and end with
  [`brass_doctor()`](https://brassbe1982.github.io/BrassDB/reference/brass_doctor.md).
  Upgrades back up first, migrate, and restart one process at a time; a
  rollback script returns to the previous release.
- `brass_install_sqlite_compat(grant_to = )` grants the app’s login use
  of the `brass_compat` schema when the owner installs it.
- `tools/shiny_load/`: a load test over the real Shiny protocol (page,
  then websocket, through nginx) with a clinic-like app, and its results
  in `bench/phase8_shiny_load.csv`.

## BrassDB 0.6.0

Phase 7 preparation (no change to behaviour).

- Three vignettes: “Getting started with BrassDB” (runs on SQLite),
  “Moving an existing SQLite app to PostgreSQL” and “Clinics, documents
  and background jobs”.
- `_pkgdown.yml` for the reference site, with the functions grouped by
  task.
- `DECISIONS.md`: D7 (fork gates checked, none met, no fork) and D8 (the
  name “BrassDB” is free on CRAN).

## BrassDB 0.5.0

Phase 5: multi-clinic and documents.

- Clinic scoping. `brass_config(clinic_id = )` (or `BRASSDB_CLINIC_ID`)
  sets the clinic of every PostgreSQL connection;
  [`brass_with_clinic()`](https://brassbe1982.github.io/BrassDB/reference/brass_with_clinic.md)
  changes it for one transaction;
  [`brass_clinic_id()`](https://brassbe1982.github.io/BrassDB/reference/brass_with_clinic.md).
  [`brass_clinic_scope()`](https://brassbe1982.github.io/BrassDB/reference/brass_clinic_scope.md)
  (and
  [`brass_clinic_scope_sql()`](https://brassbe1982.github.io/BrassDB/reference/brass_clinic_scope.md)
  for migrations) adds `clinic_id` and a row-level security policy that
  fails closed: no clinic set, no rows.
  [`brass_clinic_status()`](https://brassbe1982.github.io/BrassDB/reference/brass_clinic_status.md).
  Logins that own the tables bypass the policy, so apps connect with a
  login that does not.
- Document store.
  [`brass_document_put()`](https://brassbe1982.github.io/BrassDB/reference/brass_document_put.md),
  [`brass_document_get()`](https://brassbe1982.github.io/BrassDB/reference/brass_document_put.md),
  [`brass_document_info()`](https://brassbe1982.github.io/BrassDB/reference/brass_document_put.md),
  [`brass_document_delete()`](https://brassbe1982.github.io/BrassDB/reference/brass_document_put.md):
  content-addressed files named by SHA-256, type checked by content,
  size limit, metadata in `brass_documents`
  ([`brass_document_setup()`](https://brassbe1982.github.io/BrassDB/reference/brass_document_setup.md)).
  [`brass_document_reconcile()`](https://brassbe1982.github.io/BrassDB/reference/brass_document_reconcile.md)
  finds orphan, missing and damaged files. An upload killed between the
  file move and the commit leaves no document.
- Background jobs.
  [`brass_job_submit()`](https://brassbe1982.github.io/BrassDB/reference/brass_job_submit.md),
  [`brass_job_status()`](https://brassbe1982.github.io/BrassDB/reference/brass_job_submit.md),
  [`brass_job_result()`](https://brassbe1982.github.io/BrassDB/reference/brass_job_submit.md),
  [`brass_job_cancel()`](https://brassbe1982.github.io/BrassDB/reference/brass_job_submit.md),
  [`brass_job_worker()`](https://brassbe1982.github.io/BrassDB/reference/brass_job_worker.md),
  [`brass_job_recover()`](https://brassbe1982.github.io/BrassDB/reference/brass_job_worker.md),
  [`brass_job_setup()`](https://brassbe1982.github.io/BrassDB/reference/brass_job_setup.md).
  Workers in separate processes claim jobs with `FOR UPDATE SKIP LOCKED`
  on PostgreSQL.
- `brass_config(backup_user, backup_password)`
  (`BRASSDB_PG_BACKUP_USER`, `BRASSDB_PG_BACKUP_PASSWORD`):
  [`brass_backup()`](https://brassbe1982.github.io/BrassDB/reference/brass_backup.md)
  runs `pg_dump` and counts rows as that login. With clinic scoping, it
  must bypass row-level security (`BYPASSRLS`); a login that cannot read
  every row now gets a clear error instead of pg_dump’s.
- New imports: `openssl` (SHA-256) and `jsonlite` (job payloads), both
  MIT.

## BrassDB 0.4.1

- On `sqlite_compat` pools, `CREATE INDEX IF NOT EXISTS` is skipped when
  the index already exists. PostgreSQL refuses that statement from a
  login that does not own the table even when there is nothing to do, so
  an app running with a restricted login (CAIMS’s `caims_app`) failed at
  the messaging outbox. A missing index still needs the owner, as it
  should.

## BrassDB 0.4.0

Phase 4: CAIMS on PostgreSQL.

- `brass_config(sqlite_compat = TRUE)`: PostgreSQL connections that
  accept SQL written for SQLite.
  [`brass_sqlite_sql()`](https://brassbe1982.github.io/BrassDB/reference/brass_sqlite_sql.md)
  shows the rewrite of one statement;
  [`brass_install_sqlite_compat()`](https://brassbe1982.github.io/BrassDB/reference/brass_install_sqlite_compat.md)
  creates SQLite’s date, string and aggregate functions in schema
  `brass_compat`. Transactions on these pools take one advisory lock, as
  `BEGIN IMMEDIATE` lets one writer in at a time.
- [`brass_config()`](https://brassbe1982.github.io/BrassDB/reference/brass_config.md)
  gains `schema` (the schema tables live in) and `local_tz` (what
  SQLite’s `'localtime'` means on the server).
- `options(brassdb.sqlite_to_postgres = ...)` redirects every
  [`brass_connect()`](https://brassbe1982.github.io/BrassDB/reference/brass_connect.md)
  path to its own PostgreSQL database copied from a template, to run a
  SQLite test suite on PostgreSQL;
  [`brass_drop_redirected()`](https://brassbe1982.github.io/BrassDB/reference/brass_drop_redirected.md);
  [`brass_engine()`](https://brassbe1982.github.io/BrassDB/reference/brass_engine.md).
- `options(brassdb.compat_error_log = file)` logs refused statements.
- [`brass_check_backup()`](https://brassbe1982.github.io/BrassDB/reference/brass_check_backup.md)
  checks a backup before a restore on either engine (SQLite file or
  `pg_dump` archive).
- [`brass_translate_schema()`](https://brassbe1982.github.io/BrassDB/reference/brass_translate_schema.md)
  maps a declared `BOOLEAN` to `INTEGER` when
  `flags_to_boolean = FALSE`.
- `DEFAULT CURRENT_TIMESTAMP` at the end of a column list no longer
  loses the closing parenthesis in the DDL rewrite.

## BrassDB 0.3.0

Phase 3: CAIMS on BrassDB, still on SQLite.

- Transition API for apps that call DBI directly:
  [`brass_connect()`](https://brassbe1982.github.io/BrassDB/reference/brass_connect.md)
  and
  [`brass_release()`](https://brassbe1982.github.io/BrassDB/reference/brass_connect.md)
  (a pooled connection per SQLite file, released safely more than once),
  [`brass_with_transaction()`](https://brassbe1982.github.io/BrassDB/reference/brass_with_transaction.md),
  [`brass_begin()`](https://brassbe1982.github.io/BrassDB/reference/brass_with_transaction.md),
  [`brass_commit()`](https://brassbe1982.github.io/BrassDB/reference/brass_with_transaction.md),
  [`brass_rollback()`](https://brassbe1982.github.io/BrassDB/reference/brass_with_transaction.md).
  Transactions start with `BEGIN IMMEDIATE`, nest as savepoints, and
  code that calls
  [`brass_connect()`](https://brassbe1982.github.io/BrassDB/reference/brass_connect.md)
  inside one joins it.
  [`brass_pool_for()`](https://brassbe1982.github.io/BrassDB/reference/brass_pool_for.md),
  [`brass_close_path()`](https://brassbe1982.github.io/BrassDB/reference/brass_close_path.md).
- [`brass_open_connections()`](https://brassbe1982.github.io/BrassDB/reference/brass_open_connections.md)
  with `options(brassdb.track_connections = TRUE)` lists connections
  checked out and never released.
- [`brass_migrate()`](https://brassbe1982.github.io/BrassDB/reference/brass_migrate.md)
  runs R migrations (`NNNN_name.R`) as well as SQL ones, with `con` and
  `pool` defined, inside the migration’s transaction.
- [`brass_check_sqlite_file()`](https://brassbe1982.github.io/BrassDB/reference/brass_check_sqlite_file.md)
  checks a SQLite file before a restore.
- Pools keep their timers on a private `later` loop, so
  [`shiny::testServer()`](https://rdrr.io/pkg/shiny/man/testServer.html)
  and promise code that waits for the global loop to empty no longer
  hang, and pools are closed at exit, so R no longer reports their idle
  connections as “deleted before being returned”.
- `bench/caims_baseline.R --brassdb` runs the ten CAIMS operations
  through the legacy pools; `tools/caims_concurrent_posting.R` posts
  invoices from several R processes at once.

## BrassDB 0.2.0

Phase 2: migrations and portability.

- [`brass_migrate()`](https://brassbe1982.github.io/BrassDB/reference/brass_migrate.md),
  [`brass_migration_status()`](https://brassbe1982.github.io/BrassDB/reference/brass_migration_status.md):
  ordered SQL migration files (`NNNN_name.sql`, or `.sqlite.sql` /
  `.postgres.sql` variants), each applied in its own transaction with
  its registry row, under a lock, with a SHA-256 checksum that refuses
  edits to applied files. The registry is the CAIMS `schema_migrations`
  table plus a `checksum` column, so CAIMS history is kept.
- Dialect helpers:
  [`brass_sql_now()`](https://brassbe1982.github.io/BrassDB/reference/brass_sql.md),
  [`brass_sql_today()`](https://brassbe1982.github.io/BrassDB/reference/brass_sql.md),
  [`brass_sql_date()`](https://brassbe1982.github.io/BrassDB/reference/brass_sql.md),
  [`brass_sql_date_add()`](https://brassbe1982.github.io/BrassDB/reference/brass_sql.md),
  [`brass_sql_period()`](https://brassbe1982.github.io/BrassDB/reference/brass_sql.md),
  [`brass_sql_bool()`](https://brassbe1982.github.io/BrassDB/reference/brass_sql.md),
  [`brass_sql_identity()`](https://brassbe1982.github.io/BrassDB/reference/brass_sql.md),
  and
  [`brass_upsert()`](https://brassbe1982.github.io/BrassDB/reference/brass_upsert.md)
  (`ON CONFLICT`, replacing `INSERT OR REPLACE` / `INSERT OR IGNORE`).
- [`brass_translate_schema()`](https://brassbe1982.github.io/BrassDB/reference/brass_translate_schema.md),
  [`brass_write_schema()`](https://brassbe1982.github.io/BrassDB/reference/brass_write_schema.md):
  PostgreSQL DDL from a SQLite database, checked against its data (0/1
  flags to BOOLEAN, money to NUMERIC(18,2), dates to DATE/TIMESTAMPTZ, R
  Date and POSIXct numbers recognised), with review notes for everything
  that needs a person.
- [`brass_copy_database()`](https://brassbe1982.github.io/BrassDB/reference/brass_copy_database.md),
  [`brass_table_checksum()`](https://brassbe1982.github.io/BrassDB/reference/brass_table_checksum.md):
  SQLite to PostgreSQL, table by table, identity sequences reset,
  foreign keys validated one by one, and row counts plus value checksums
  compared on every table.
- [`brass_backup()`](https://brassbe1982.github.io/BrassDB/reference/brass_backup.md),
  [`brass_restore()`](https://brassbe1982.github.io/BrassDB/reference/brass_restore.md):
  SQLite online backup and `pg_dump`, with a manifest (SHA-256, row
  counts). Restore verifies the file first and keeps a safety backup of
  the current data.
- PostgreSQL connections now return 64-bit integers as numbers and hide
  NOTICE messages.
- `tools/caims_copy_check.R`: the phase 2 exit check on the CAIMS
  fixture.

## BrassDB 0.1.0

Phase 1: the core layer, on SQLite and PostgreSQL behind one API.

- [`brass_config()`](https://brassbe1982.github.io/BrassDB/reference/brass_config.md)
  reads settings from arguments, a DCF settings file or `BRASSDB_*`
  environment variables, and hides the password when printed.
- [`brass_pool()`](https://brassbe1982.github.io/BrassDB/reference/brass_pool.md),
  [`brass_close()`](https://brassbe1982.github.io/BrassDB/reference/brass_close.md),
  [`brass_pools()`](https://brassbe1982.github.io/BrassDB/reference/brass_pools.md):
  one bounded pool per process (`pool_max`, `checkout_timeout`), with
  engine defaults set on every new connection: WAL, `busy_timeout`,
  foreign keys and `synchronous` on SQLite; `statement_timeout`,
  `lock_timeout`, `idle_in_transaction_session_timeout` and
  `application_name` on PostgreSQL.
- [`brass_query()`](https://brassbe1982.github.io/BrassDB/reference/brass_query.md),
  [`brass_execute()`](https://brassbe1982.github.io/BrassDB/reference/brass_query.md):
  parameterised SQL with `?` placeholders on both engines.
  [`brass_insert()`](https://brassbe1982.github.io/BrassDB/reference/brass_insert.md)
  returns the new key with `INSERT ... RETURNING`.
  [`brass_ident()`](https://brassbe1982.github.io/BrassDB/reference/brass_ident.md)
  quotes identifiers.
- [`brass_transaction()`](https://brassbe1982.github.io/BrassDB/reference/brass_transaction.md):
  one pinned connection, savepoints for nesting, `BEGIN IMMEDIATE` on
  SQLite, and bounded retry with backoff on `brassdb_busy`,
  `brassdb_deadlock` (40P01) and `brassdb_serialization` (40001).
- [`brass_audit()`](https://brassbe1982.github.io/BrassDB/reference/brass_audit.md),
  [`brass_with_actor()`](https://brassbe1982.github.io/BrassDB/reference/brass_with_actor.md),
  [`brass_audit_setup()`](https://brassbe1982.github.io/BrassDB/reference/brass_audit_setup.md):
  audit rows written in the caller’s transaction, never silently
  discarded.
- [`brass_metrics()`](https://brassbe1982.github.io/BrassDB/reference/brass_metrics.md),
  [`brass_metrics_reset()`](https://brassbe1982.github.io/BrassDB/reference/brass_metrics.md),
  [`brass_metrics_write()`](https://brassbe1982.github.io/BrassDB/reference/brass_metrics_write.md),
  [`brass_health()`](https://brassbe1982.github.io/BrassDB/reference/brass_health.md):
  counters and latency percentiles in memory, with an optional table
  sink.
- Errors are classed conditions inheriting from `brassdb_error`.
- Tests run unchanged on both engines, including 8 concurrent writer
  processes.

## BrassDB 0.0.0.9000

- Phase 0 skeleton (maintainer: Ibrahim Niankara; funder: BRASS Digital
  Lab): package structure, CI on Windows and Ubuntu with a PostgreSQL
  service, the CAIMS SQL inventory tool and the SQLite baseline.
