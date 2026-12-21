# Check a BrassDB deployment end to end

One command to run after every install, upgrade or power cut. It checks
that the pool connects, that the app's login is not a superuser and does
not own its tables (so clinic scoping applies), that timeouts are set,
that the pool budget fits the server, that WAL archiving is alive, that
the newest backup is recent, that no migration is pending, that the
document store matches its metadata, that no job is stuck, and that
every app process sent a heartbeat. Checks that do not apply, or that
the login may not see, are reported as `skip`.

## Usage

``` r
brass_doctor(
  pool = "default",
  migrations = NULL,
  backup_dir = NULL,
  backup_max_age_hours = 26,
  base_backup_max_age_days = 8,
  document_store = NULL,
  app = NULL,
  app_processes = NULL
)
```

## Arguments

- pool:

  Pool name.

- migrations:

  Folder of migrations to compare with the database, or `NULL`.

- backup_dir:

  Folder of backups; the newest file must be younger than
  `backup_max_age_hours`. `NULL` skips the check. When it holds a `base`
  folder (packs with recovery to a point in time), the newest base
  backup must be younger than `base_backup_max_age_days`.

- backup_max_age_hours:

  Age limit of the newest backup.

- base_backup_max_age_days:

  Age limit of the newest base backup.

- document_store:

  Root of the document store, or `NULL` to skip.

- app:

  App name for the heartbeat check (see
  [`brass_heartbeat()`](https://brassbe1982.github.io/BrassDB/reference/brass_heartbeat.md)),
  or `NULL`.

- app_processes:

  Expected number of app processes, to check heartbeats and
  `max_connections`.

## Value

A data frame of class `brass_doctor` with `check`, `status` (`ok`,
`warn`, `fail`, `skip`) and `detail`. Printing it shows a report;
`all(x$status != "fail")` tells a script whether to go on.

## Examples

``` r
brass_pool(brass_config("sqlite", path = tempfile(fileext = ".db")))
brass_doctor()
#> BrassDB doctor
#>   [OK  ] connect      sqlite, round trip 0.8 ms
#>   [OK  ] sqlite       journal_mode wal, quick_check ok
#>   [SKIP] jobs         no brass_jobs table
#>   [SKIP] outbox       no brass_outbox table
#>   [SKIP] audit_chain  audit log not chained (brass_audit_chain_setup())
#>   [OK  ] extracts     1 analytics tables, oldest refreshed 0.0 h ago
#>   [SKIP] extracts     BrassDB query failed on pool 'default' (brassdb_sql).
#> Caused by: no such table: sales
#>   [FAIL] assistant    model posit (Posit AI free trial: sign in once in a browser); 0 statements in 24 h (0 refused, 0 failed); no brass_chat_log table (brass_chat_setup())
#>   3 ok, 0 warn, 1 fail, 4 skip
brass_close()
```
