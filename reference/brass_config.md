# Build a BrassDB configuration

Collects connection settings, pool limits and engine defaults in one
object. Every argument falls back to an environment variable, so secrets
stay out of code and out of git: `BRASSDB_ENGINE`, `BRASSDB_PATH`
(SQLite file), `BRASSDB_PG_HOST`, `BRASSDB_PG_PORT`, `BRASSDB_PG_DB`,
`BRASSDB_PG_USER`, `BRASSDB_PG_PASSWORD`, `BRASSDB_POOL_MAX`,
`BRASSDB_CHECKOUT_TIMEOUT`.

## Usage

``` r
brass_config(
  engine = NULL,
  path = NULL,
  host = NULL,
  port = NULL,
  dbname = NULL,
  user = NULL,
  password = NULL,
  pool_min = NULL,
  pool_max = NULL,
  checkout_timeout = NULL,
  idle_timeout = NULL,
  busy_timeout_ms = NULL,
  journal_mode = NULL,
  foreign_keys = NULL,
  synchronous = NULL,
  statement_timeout_ms = NULL,
  lock_timeout_ms = NULL,
  idle_in_transaction_timeout_ms = NULL,
  application_name = NULL,
  max_retries = NULL,
  retry_base_ms = NULL,
  audit_table = NULL,
  sqlite_compat = NULL,
  schema = NULL,
  local_tz = NULL,
  clinic_id = NULL,
  backup_user = NULL,
  backup_password = NULL,
  write_lock = NULL,
  file = NULL,
  ...
)
```

## Arguments

- engine:

  `"sqlite"` or `"postgres"`.

- path:

  SQLite database file. Use `":memory:"` only for tests.

- host, port, dbname, user, password:

  PostgreSQL connection settings.

- pool_min, pool_max:

  Smallest and largest number of open connections.

- checkout_timeout:

  Seconds to wait for a free connection before raising
  `brassdb_pool_exhausted`.

- idle_timeout:

  Seconds an idle connection above `pool_min` stays open.

- busy_timeout_ms:

  SQLite: milliseconds to wait on a locked database.

- journal_mode:

  SQLite journal mode, `"WAL"` by default.

- foreign_keys:

  SQLite: enforce foreign keys.

- synchronous:

  SQLite synchronous setting, `"NORMAL"` by default (safe with WAL).

- statement_timeout_ms, lock_timeout_ms, idle_in_transaction_timeout_ms:

  PostgreSQL session timeouts. `0` disables one.

- application_name:

  PostgreSQL application name, shown in `pg_stat_activity`.

- max_retries:

  Retries of a transaction or statement after a busy, deadlock or
  serialization error.

- retry_base_ms:

  Base delay of the exponential backoff between retries.

- audit_table:

  Table that
  [`brass_audit()`](https://brassbe1982.github.io/BrassDB/reference/brass_audit.md)
  writes to.

- sqlite_compat:

  PostgreSQL: serve SQL written for SQLite. Connections rewrite it on
  the fly (placeholders, `INSERT OR IGNORE`, `PRAGMA table_info`,
  case-insensitive `LIKE`, quoted aliases, SQLite DDL types) and find
  SQLite's date and string functions in the `brass_compat` schema,
  installed by
  [`brass_install_sqlite_compat()`](https://brassbe1982.github.io/BrassDB/reference/brass_install_sqlite_compat.md).
  For porting apps written for SQLite; see
  [`brass_sqlite_sql()`](https://brassbe1982.github.io/BrassDB/reference/brass_sqlite_sql.md).

- schema:

  PostgreSQL: schema that holds the app's tables (first on the
  `search_path`), `"public"` by default.

- local_tz:

  Time zone of SQLite's `'localtime'` modifier under `sqlite_compat`,
  `"UTC"` by default.

- clinic_id:

  The clinic (site) this pool works for; see
  [`brass_with_clinic()`](https://brassbe1982.github.io/BrassDB/reference/brass_with_clinic.md).
  On PostgreSQL every connection sets `brass.clinic_id` to it. `NULL`
  (default) sets none.

- backup_user, backup_password:

  PostgreSQL: the login
  [`brass_backup()`](https://brassbe1982.github.io/BrassDB/reference/brass_backup.md)
  runs `pg_dump` as. Tables with clinic scoping (row-level security)
  need a login that bypasses it (`BYPASSRLS`), or the dump fails rather
  than miss rows. `NULL` (default): the pool's own login.

- write_lock:

  How write transactions are ordered on PostgreSQL. `"database"`: every
  write transaction takes one database-wide advisory lock, so writers
  run one at a time as under SQLite's `BEGIN IMMEDIATE`. Safe for code
  written for SQLite (for example numbering with `MAX() + 1`), but
  writers queue. `"none"`: PostgreSQL's own row locks only, so writers
  run side by side; use
  [`brass_lock()`](https://brassbe1982.github.io/BrassDB/reference/brass_lock.md)
  or
  [`brass_next_number()`](https://brassbe1982.github.io/BrassDB/reference/brass_next_number.md)
  where order matters, and
  [`brass_scan_serial_patterns()`](https://brassbe1982.github.io/BrassDB/reference/brass_scan_serial_patterns.md)
  to find those places. Default: `"database"` when `sqlite_compat` is
  on, else `"none"`. Ignored on SQLite.

- file:

  Optional DCF settings file.

- ...:

  Further PostgreSQL connection arguments passed to
  [`RPostgres::Postgres()`](https://rpostgres.r-dbi.org/reference/Postgres.html)
  connections, such as `sslmode`.

## Value

An object of class `brass_config`.

## Details

A settings file in DCF format (`key: value` lines, as in a DESCRIPTION
file) can be given with `file`, or with the `BRASSDB_CONFIG` variable.
Keep that file outside git. Values passed as arguments win over the
file, and the file wins over environment variables.

## Examples

``` r
cfg <- brass_config("sqlite", path = tempfile(fileext = ".db"))
cfg
#> <brass_config> sqlite 
#>   path                            /tmp/RtmpDGWt1G/file19af417baae3.db
#>   host                            localhost
#>   port                            5432
#>   pool_min                        1
#>   pool_max                        10
#>   checkout_timeout                5
#>   idle_timeout                    60
#>   busy_timeout_ms                 5000
#>   journal_mode                    WAL
#>   foreign_keys                    TRUE
#>   synchronous                     NORMAL
#>   statement_timeout_ms            30000
#>   lock_timeout_ms                 10000
#>   idle_in_transaction_timeout_ms  60000
#>   application_name                BrassDB
#>   max_retries                     3
#>   retry_base_ms                   25
#>   audit_table                     brass_audit_log
#>   sqlite_compat                   FALSE
#>   schema                          public
#>   local_tz                        UTC
```
