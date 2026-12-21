# Copy a SQLite database to PostgreSQL

Creates the translated schema on `to`, copies every table from `from`
converting values to their new types, resets identity sequences, adds
the indexes and foreign keys, then compares every table: row counts and
a checksum of the values on both sides. Nothing is written to `from`.

## Usage

``` r
brass_copy_database(
  from,
  to,
  schema = NULL,
  tables = NULL,
  create = TRUE,
  validate_foreign_keys = TRUE
)
```

## Arguments

- from:

  Pool name of the SQLite source.

- to:

  Pool name of the PostgreSQL target. Its tables are created.

- schema:

  A
  [`brass_translate_schema()`](https://brassbe1982.github.io/BrassDB/reference/brass_translate_schema.md)
  result, or `NULL` to translate now.

- tables:

  Tables to copy, or `NULL` for all in `schema`.

- create:

  If `FALSE`, the tables must already exist on `to`.

- validate_foreign_keys:

  Validate each foreign key after the copy. Violations are reported, and
  that key stays `NOT VALID`.

## Value

A data frame with one row per table: row counts, checksums, `match`, and
any foreign keys that failed validation.

## Details

Values that cannot be converted stop the copy of that table with
`brassdb_copy`, naming the column and an example, so no value is
silently lost. Empty strings in date and time columns become `NULL`, as
the translation notes say.

## Examples

``` r
if (FALSE) { # nzchar(Sys.getenv("BRASSDB_PG_HOST"))
brass_pool(brass_config("sqlite", path = tempfile(fileext = ".db")), name = "from")
brass_execute("CREATE TABLE brassdb_example (id INTEGER PRIMARY KEY, v TEXT)", pool = "from")
brass_execute("INSERT INTO brassdb_example (v) VALUES ('a')", pool = "from")
# host, user and password come from the BRASSDB_PG_* variables
brass_pool(brass_config("postgres"), name = "to")
brass_copy_database("from", "to")
brass_execute("DROP TABLE brassdb_example", pool = "to")
brass_close("from")
brass_close("to")
}
```
