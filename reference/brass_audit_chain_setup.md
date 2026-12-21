# Tamper-evident audit log

Seals audit rows into a hash chain: each sealed row gets a sequence
number and the SHA-256 of its own values joined to the previous row's
hash. Change, delete or insert any sealed row and `brass_audit_verify()`
reports the first place the chain breaks.

## Usage

``` r
brass_audit_chain_setup(app_role = NULL, pool = "default")

brass_audit_seal(
  batch = 5000L,
  anchor_file = NULL,
  restart = FALSE,
  pool = "default"
)

brass_audit_verify(
  anchors = TRUE,
  anchor_file = NULL,
  chunk = 10000L,
  pool = "default"
)

brass_audit_seal_handler(pool = "default")
```

## Arguments

- app_role:

  PostgreSQL role of the app login, to lose `UPDATE` and `DELETE` on the
  audit table except the chain columns. `NULL` leaves grants alone.

- pool:

  Pool name.

- batch:

  Most rows sealed in one call.

- anchor_file:

  Optional file outside the database to append the new chain head to
  (`seq,hash,rows,sealed_at`).

- restart:

  Drop the existing chain and seal every row again (after a move to
  another engine). Refused when `anchor_file` holds anchors, as it would
  no longer match.

- anchors:

  Also compare the chain with the anchors in `brass_audit_anchor`, and
  with those in `anchor_file` when given.

- chunk:

  Rows read at a time.

## Value

`brass_audit_chain_setup()`: `TRUE`, invisibly.

`brass_audit_seal()`: a list with `sealed` (rows), `head_seq` and
`head_hash`.

`brass_audit_verify()`: a list with `ok`, `checked` (rows), `unsealed`
(rows not yet sealed), `first_bad_seq` and `problem` (text, or `NA`).

`brass_audit_seal_handler()`: a handler for
[`brass_job_worker()`](https://brassbe1982.github.io/BrassDB/reference/brass_job_worker.md)
or
[`brass_outbox_dispatch()`](https://brassbe1982.github.io/BrassDB/reference/brass_emit.md)
that seals, with `anchor_file` from the payload or
`BRASSDB_AUDIT_ANCHOR_FILE`.

## Details

Rows are written as before by
[`brass_audit()`](https://brassbe1982.github.io/BrassDB/reference/brass_audit.md),
with no extra lock, so audited transactions still run side by side. A
sealer, usually the job worker every minute, calls `brass_audit_seal()`,
which takes the rows not yet sealed in the order they were committed and
chains them. Rows wait at most one sealing interval unprotected.

Whoever can rewrite the whole table could also recompute the chain. Two
things close that gap: every seal records the head of the chain in
`brass_audit_anchor`, and `anchor_file` appends the same line to a file
outside the database (the backup disk, the offsite copy). Verifying
against that file proves the database still holds the chain that was
sealed then. On PostgreSQL, also revoke `UPDATE` and `DELETE` on the
audit table from the app login: `brass_audit_chain_setup(app_role = )`
does it and grants it only the two chain columns the sealer writes.

The hash covers every column of the audit table except the two chain
columns, by name, as the database renders them as text. A chain sealed
on SQLite is verified on SQLite: after moving a database to PostgreSQL,
seal it again from the start with `brass_audit_seal(restart = TRUE)`
once.

## Examples

``` r
brass_pool(brass_config("sqlite", path = tempfile(fileext = ".db")))
brass_audit_setup(); brass_audit_chain_setup()
brass_with_actor("caissiere", function() brass_audit("payment", "caisse", record_id = 1))
brass_audit_seal()
#> $sealed
#> [1] 1
#> 
#> $head_seq
#> [1] 1
#> 
#> $head_hash
#> [1] "7e295d90ba8e9bde7ddc66d54bb533a2fb384c020242bb4660ade0d12964adde"
#> 
brass_audit_verify()$ok
#> [1] TRUE
brass_close()
```
