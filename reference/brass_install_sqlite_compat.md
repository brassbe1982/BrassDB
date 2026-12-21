# Install the SQLite compatibility functions in PostgreSQL

Creates (or replaces) the `brass_compat` schema with SQLite's date and
string functions, so a `sqlite_compat` pool can run SQL written for
SQLite. Run it once per database, as a role allowed to create schemas.

## Usage

``` r
brass_install_sqlite_compat(pool = "default", grant_to = character())
```

## Arguments

- pool:

  Pool name of a PostgreSQL pool.

- grant_to:

  Logins that will use the functions (the app's login when the installer
  is the owner), granted `USAGE` on the schema.

## Value

`TRUE` invisibly.

## Examples

``` r
if (FALSE) { # nzchar(Sys.getenv("BRASSDB_PG_HOST"))
brass_pool(brass_config("postgres"))
brass_install_sqlite_compat()
brass_query("SELECT brass_compat.julianday('2026-01-01') AS d")
brass_close()
}
```
