# SQL written for SQLite, for PostgreSQL

Rewrites one statement written for SQLite so PostgreSQL accepts it, as
the connections of a `sqlite_compat` pool do for every statement:

## Usage

``` r
# S4 method for class 'BrassCompatDriver'
dbConnect(drv, ...)

# S4 method for class 'BrassCompatConnection,character'
dbSendQuery(conn, statement, params = NULL, ...)

brass_sqlite_sql(sql, con = NULL)
```

## Arguments

- drv, conn, statement, params, ...:

  DBI method arguments.

- sql:

  One SQL statement.

- con:

  Optional PostgreSQL connection, used to find the conflict key of
  `INSERT OR REPLACE`.

## Value

The rewritten statement.

## Details

- `?` placeholders become `$1`, `$2`, ...;

- `INSERT OR IGNORE` becomes `INSERT ... ON CONFLICT DO NOTHING`, and
  `INSERT OR REPLACE` / `REPLACE INTO` an upsert on the table's primary
  key or a unique key covered by the inserted columns;

- `PRAGMA table_info(t)` reads `information_schema`; other pragmas are
  answered without effect (`integrity_check` answers `ok`);

- `LIKE` becomes `ILIKE`, as SQLite's `LIKE` ignores case;

- aliases written as strings (`AS 'Total'`) become quoted identifiers;

- in `CREATE TABLE` and `ALTER TABLE ... ADD COLUMN`, SQLite types and
  defaults become PostgreSQL ones (`INTEGER PRIMARY KEY AUTOINCREMENT`
  an identity column, `DATETIME` and `DATE` text, `REAL` double
  precision, `BOOLEAN` integer, `CURRENT_TIMESTAMP` the same text SQLite
  stores).

Date and string functions ([`date()`](https://rdrr.io/r/base/date.html),
`datetime()`, [`strftime()`](https://rdrr.io/r/base/strptime.html),
`julianday()`, `ifnull()`, `group_concat()`, `last_insert_rowid()`, ...)
are left as they are:
[`brass_install_sqlite_compat()`](https://brassbe1982.github.io/BrassDB/reference/brass_install_sqlite_compat.md)
creates them in PostgreSQL.

## Examples

``` r
brass_sqlite_sql("SELECT name AS 'Nom' FROM patients WHERE name LIKE ? AND id = ?")
#> [1] "SELECT name AS \"Nom\" FROM patients WHERE name ILIKE $1 AND id = $2"
brass_sqlite_sql("INSERT OR IGNORE INTO roles (role_name) VALUES (?)")
#> [1] "INSERT INTO roles (role_name) VALUES ($1) ON CONFLICT DO NOTHING"
```
