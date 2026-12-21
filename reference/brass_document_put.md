# Document store

Files (scans, lab results, contracts) are kept outside the database in a
content-addressed store: each file is saved once under its SHA-256 hash,
and a row in `brass_documents` holds its metadata. The database row is
the record of the document; the file is never edited in place.

## Usage

``` r
brass_document_put(
  file,
  original_name = basename(file),
  category = NA_character_,
  owner_type = NA_character_,
  owner_id = NA_character_,
  max_bytes = getOption("brassdb.document_max_bytes", 20 * 1024^2),
  types = brass_document_types()$extension,
  store = NULL,
  pool = "default"
)

brass_document_get(
  id,
  verify = TRUE,
  dest = NULL,
  store = NULL,
  pool = "default"
)

brass_document_info(id, pool = "default")

brass_document_delete(id, purge = FALSE, store = NULL, pool = "default")
```

## Arguments

- file:

  Path of the file to store.

- original_name:

  Name shown to users, `basename(file)` by default.

- category:

  Free label, such as `"equipment"` or `"lab_result"`.

- owner_type, owner_id:

  The record the document belongs to, such as `"employee"` and `12`.

- max_bytes:

  Largest accepted size, 20 MB by default (option
  `brassdb.document_max_bytes`).

- types:

  Accepted extensions; see
  [`brass_document_types()`](https://brassbe1982.github.io/BrassDB/reference/brass_document_types.md).

- store:

  Store folder.

- pool:

  Pool name.

- id:

  Document id.

- verify:

  Check the file's hash before returning it.

- dest:

  Optional path to copy the file to, such as a 'shiny'
  `downloadHandler()`'s `file`.

- purge:

  `FALSE` (default) marks the document deleted and keeps its file, as
  medical records are kept. `TRUE` removes the row, and the file when no
  other document uses it.

## Value

`brass_document_put()`: a one-row data frame with `id`, `sha256`,
`size_bytes`, `mime_type` and `original_name`.

`brass_document_get()`: the path of the stored file (or `dest`). Raises
`brassdb_document_corrupt` if the file does not match its hash and
`brassdb_document_missing` if it is gone.

`brass_document_info()`: the metadata row (zero rows if unknown).

`brass_document_delete()`: `TRUE` if a document was deleted, invisibly.

## Details

`brass_document_put()` checks the file (size, and that its first bytes
match its extension), copies it into the store's `staging` folder,
hashes the copy, moves it to `objects/ab/cd/<hash>` and then inserts the
metadata row in a transaction. If the process dies between the move and
the commit, the file is left without a row: no document refers to it,
and
[`brass_document_reconcile()`](https://brassbe1982.github.io/BrassDB/reference/brass_document_reconcile.md)
removes it later. A document row therefore always has its file, and
every file matches its name.

The store folder is `store`, or the option `brassdb.document_root`, or
the environment variable `BRASSDB_DOCUMENT_ROOT`. Create the table with
[`brass_document_setup()`](https://brassbe1982.github.io/BrassDB/reference/brass_document_setup.md)
(or a migration).

When the app has an audit table
([`brass_audit_setup()`](https://brassbe1982.github.io/BrassDB/reference/brass_audit_setup.md)),
every store, read, delete and purge writes an audit row
(`document_stored`, `document_read`, `document_deleted`,
`document_purged`, module `documents`), and so does a refusal by the
access rule (`document_refused`, `success = FALSE`). Stores, deletes and
purges are audited in the same transaction as the change.

## Examples

``` r
brass_pool(brass_config("sqlite", path = tempfile(fileext = ".db")))
store <- tempfile("store")
brass_document_setup()
f <- tempfile(fileext = ".txt"); writeLines("hello", f)
d <- brass_document_put(f, category = "note", store = store)
readLines(brass_document_get(d$id, store = store))
#> [1] "hello"
brass_document_reconcile(store = store)$summary
#>   documents files orphans missing corrupt staging removed
#> 1         1     1       0       0       0       0       0
brass_close()
```
