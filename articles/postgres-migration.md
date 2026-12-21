# Moving an existing SQLite app to PostgreSQL

This vignette follows the route the CAIMS hospital platform took: first
move the app onto BrassDB while it still runs on SQLite, then change the
engine. The chunks need a PostgreSQL server and are not run here.

## Step 1: the transition API, still on SQLite

An app that calls DBI directly changes one line at a time:

| Before | After |
|----|----|
| `con <- dbConnect(RSQLite::SQLite(), db_path)` | `con <- brass_connect(db_path)` |
| `dbDisconnect(con)` | `brass_release(con)` |
| `dbWithTransaction(con, {...})` | `brass_with_transaction(con, {...})` |
| `dbBegin(con)` / `dbCommit(con)` | `brass_begin(con)` / `brass_commit(con)` |

[`brass_connect()`](https://brassbe1982.github.io/BrassDB/reference/brass_connect.md)
takes a connection from a bounded pool, one per database file.
Transactions start with `BEGIN IMMEDIATE`, and a helper that calls
[`brass_connect()`](https://brassbe1982.github.io/BrassDB/reference/brass_connect.md)
inside a transaction gets the same connection, so it joins the
transaction instead of waiting for its lock. To find connections that
are never released:

``` r

options(brassdb.track_connections = TRUE)
brass_open_connections()
```

## Step 2: copy the data and compare it

``` r

brass_pool(brass_config("sqlite", path = "data/app.db"), name = "old")
brass_pool(brass_config("postgres", dbname = "app", user = "app_owner"), name = "new")
res <- brass_copy_database(from = "old", to = "new")
res[!res$match, ]               # every table: row counts and checksums compared
```

`brass_translate_schema("old")` gives the PostgreSQL schema the copy
creates, so it can be reviewed first
([`brass_write_schema()`](https://brassbe1982.github.io/BrassDB/reference/brass_write_schema.md)
writes it to a file). Dates that SQLite stored as numbers are converted
to their text form.

## Step 3: run the app’s SQL on PostgreSQL

A PostgreSQL pool with `sqlite_compat = TRUE` accepts the SQL the app
already writes for SQLite:

``` r

brass_pool(brass_config("postgres", dbname = "app", user = "app_user",
                        sqlite_compat = TRUE, local_tz = "Africa/Ouagadougou"))
brass_install_sqlite_compat()   # once per database, as its owner
```

Placeholders, `INSERT OR IGNORE/REPLACE`, `PRAGMA`, SQLite types in DDL
and functions such as [`date()`](https://rdrr.io/r/base/date.html),
[`strftime()`](https://rdrr.io/r/base/strptime.html), `julianday()` and
`last_insert_rowid()` behave as on SQLite. Transactions take one
advisory lock, so writers still go one at a time, as with
`BEGIN IMMEDIATE`. A few things are ported by hand: bare columns in
`GROUP BY`, aliases in `HAVING`, and SQLite triggers.
`options(brassdb.compat_error_log = file)` lists each statement
PostgreSQL refuses, with the SQL it received.

## Step 4: the app’s whole test suite on PostgreSQL

``` r

options(brassdb.sqlite_to_postgres = list(config = brass_config("postgres", dbname = "postgres"),
                                          template = "app_template"))
testthat::test_dir("tests/testthat")
brass_drop_redirected()
```

Every `brass_connect(path)` in the tests then opens its own database
copied from the template, so the suite runs unchanged on the new engine.

## Step 5: least privilege, backup and restore

Use separate logins: an owner that runs migrations, an app login that
only reads and writes rows, and a backup login.
[`brass_backup()`](https://brassbe1982.github.io/BrassDB/reference/brass_backup.md)
runs `pg_dump` (set `backup_user` in
[`brass_config()`](https://brassbe1982.github.io/BrassDB/reference/brass_config.md)),
[`brass_check_backup()`](https://brassbe1982.github.io/BrassDB/reference/brass_check_backup.md)
restores it into a scratch database and compares every table, and
[`brass_restore()`](https://brassbe1982.github.io/BrassDB/reference/brass_restore.md)
brings it back.
