# Check a generated SQL statement before it runs

The assistant
([`brass_chat()`](https://brassbe1982.github.io/BrassDB/reference/brass_chat.md))
runs SQL written by a language model. Before any of it reaches the
database, `brass_chat_check_sql()` refuses what a question never needs:
more than one statement, anything but `SELECT` / `WITH` / `VALUES`,
data-changing words anywhere in the statement (also inside a `WITH`),
`SELECT ... INTO`, row locks, functions that read files, change
settings, sleep, signal other sessions or run text as SQL, the system
catalogues, and every table or view that is not on the list the
assistant was given. Text inside string literals and comments is ignored
when looking for these words; quoted identifiers are not.

## Usage

``` r
brass_chat_check_sql(
  sql,
  allowed = character(),
  hidden = character(),
  engine = c("postgres", "sqlite", "duckdb"),
  schemas = character()
)
```

## Arguments

- sql:

  The statement.

- allowed:

  Names of the tables and views the statement may read.

- hidden:

  Names of other tables and views in the database. A statement that
  names any of them is refused. Tables whose name starts with `brass_`
  are always refused.

- engine:

  `"postgres"`, `"sqlite"` or `"duckdb"`: adds the engine's own
  dangerous functions and catalogues.

- schemas:

  Names of the schemas and databases of the connection (for example from
  `pg_namespace`). A table named with any of them in front
  (`schema.table`) is refused, so the assistant always reads the
  filtered tables it was given. The engine's own (`main`, `temp`,
  `public`, ...) are always included.

## Value

The statement with its comments removed and without a trailing
semicolon, invisibly: run this text, not the original, so the database
reads exactly what was checked. A refusal is an error of class
`brassdb_chat_refused` whose message says why, in words that can be
shown to the model so it can correct itself.

## Details

The check is the first of three locks. The statement then runs in a
read-only transaction (PostgreSQL) or with `PRAGMA query_only` (SQLite),
and on PostgreSQL under a role that can only `SELECT` the allowed tables
(see
[`brass_chat_setup()`](https://brassbe1982.github.io/BrassDB/reference/brass_chat_setup.md)).

## Examples

``` r
brass_chat_check_sql("SELECT COUNT(*) FROM visits", allowed = "visits")
try(brass_chat_check_sql("DELETE FROM visits", allowed = "visits"))
#> Error : Only read-only queries are accepted (SELECT or WITH); this one starts with DELETE.
try(brass_chat_check_sql("SELECT * FROM users", allowed = "visits", hidden = "users"))
#> Error : The table users is not available. Available tables: visits.
```
