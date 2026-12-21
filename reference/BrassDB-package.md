# BrassDB: governed database access for BRASS DIGITAL LAB 'shiny' applications

BrassDB sits between 'shiny' modules and the database engines.
Application code calls `brass_*()` functions and never calls
[`DBI::dbConnect()`](https://dbi.r-dbi.org/reference/dbConnect.html)
itself, so pooling, transactions, audit, migrations and clinic scoping
apply in one place on every engine.

## Details

Version 0.1 is the core layer: configuration and a bounded pool
([`brass_config()`](https://brassbe1982.github.io/BrassDB/reference/brass_config.md),
[`brass_pool()`](https://brassbe1982.github.io/BrassDB/reference/brass_pool.md)),
parameterised statements
([`brass_query()`](https://brassbe1982.github.io/BrassDB/reference/brass_query.md),
[`brass_execute()`](https://brassbe1982.github.io/BrassDB/reference/brass_query.md),
[`brass_insert()`](https://brassbe1982.github.io/BrassDB/reference/brass_insert.md)),
transactions with savepoints and bounded retry
([`brass_transaction()`](https://brassbe1982.github.io/BrassDB/reference/brass_transaction.md)),
audit in the same transaction
([`brass_audit()`](https://brassbe1982.github.io/BrassDB/reference/brass_audit.md))
and metrics
([`brass_metrics()`](https://brassbe1982.github.io/BrassDB/reference/brass_metrics.md),
[`brass_health()`](https://brassbe1982.github.io/BrassDB/reference/brass_health.md)).

Errors are classed conditions inheriting from `brassdb_error`:
`brassdb_busy`, `brassdb_deadlock`, `brassdb_serialization`,
`brassdb_timeout`, `brassdb_constraint`, `brassdb_connection`,
`brassdb_pool_exhausted`, `brassdb_config`, `brassdb_no_pool`,
`brassdb_sql`.

## See also

Useful links:

- <https://github.com/brassbe1982/BrassDB>

- <https://brassbe1982.github.io/BrassDB/>

- Report bugs at <https://github.com/brassbe1982/BrassDB/issues>

## Author

**Maintainer**: Ibrahim Niankara <Ibrahim.niankara@aau.ac.ae>

Authors:

- Ibrahim Niankara <Ibrahim.niankara@aau.ac.ae>

Other contributors:

- BRASS Digital Lab (LLC registered in Burkina Faso, RCCM
  BF-OUA-01-2026-B13-02466;
  https://brassbe1982-bdlweb.share.connect.posit.cloud/) \[funder\]
