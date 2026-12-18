# BrassDB 0.1.0

Phase 1: the core layer, on SQLite and PostgreSQL behind one API.

* `brass_config()` reads settings from arguments, a DCF settings file or
  `BRASSDB_*` environment variables, and hides the password when printed.
* `brass_pool()`, `brass_close()`, `brass_pools()`: one bounded pool per
  process (`pool_max`, `checkout_timeout`), with engine defaults set on every
  new connection: WAL, `busy_timeout`, foreign keys and `synchronous` on
  SQLite; `statement_timeout`, `lock_timeout`,
  `idle_in_transaction_session_timeout` and `application_name` on PostgreSQL.
* `brass_query()`, `brass_execute()`: parameterised SQL with `?` placeholders
  on both engines. `brass_insert()` returns the new key with
  `INSERT ... RETURNING`. `brass_ident()` quotes identifiers.
* `brass_transaction()`: one pinned connection, savepoints for nesting,
  `BEGIN IMMEDIATE` on SQLite, and bounded retry with backoff on
  `brassdb_busy`, `brassdb_deadlock` (40P01) and `brassdb_serialization` (40001).
* `brass_audit()`, `brass_with_actor()`, `brass_audit_setup()`: audit rows
  written in the caller's transaction, never silently discarded.
* `brass_metrics()`, `brass_metrics_reset()`, `brass_metrics_write()`,
  `brass_health()`: counters and latency percentiles in memory, with an
  optional table sink.
* Errors are classed conditions inheriting from `brassdb_error`.
* Tests run unchanged on both engines, including 8 concurrent writer processes.

# BrassDB 0.0.0.9000

* Phase 0 skeleton (maintainer: Ibrahim Niankara; funder: BRASS Digital Lab): package structure, CI on Windows and Ubuntu with a
  PostgreSQL service, the CAIMS SQL inventory tool and the SQLite baseline.
