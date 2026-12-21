# Check the document store against its metadata

Finds files with no document row (left by a failure between the file
move and the commit), rows whose file is missing, files that no longer
match their hash, and old staging files. With `fix = TRUE` it removes
orphan and staging files older than `grace_minutes` (younger ones may
belong to an upload still in progress). Missing and corrupt files are
only reported: restore them from a backup.

## Usage

``` r
brass_document_reconcile(
  verify = TRUE,
  fix = FALSE,
  grace_minutes = 60,
  store = NULL,
  pool = "default"
)
```

## Arguments

- verify:

  Hash every file (reads the whole store).

- fix:

  Remove old orphan and staging files.

- grace_minutes:

  Age below which an orphan is left alone.

- store:

  Store folder.

- pool:

  Pool name.

## Value

A list: `summary` (a data frame of counts), `orphans`, `missing`
(document ids), `corrupt` (document ids) and `removed` (paths).

## Examples

``` r
brass_pool(brass_config("sqlite", path = tempfile(fileext = ".db")))
brass_document_setup()
store <- file.path(tempdir(), "documents")
f <- tempfile(fileext = ".txt")
writeLines("hello", f)
brass_document_put(f, category = "note", store = store)
#>   id                                                           sha256
#> 1  1 5891b5b522d5df086d0ff0b110fbd9d21bb4fc7163af34d08286a2e846f6be03
#>   size_bytes  mime_type        original_name
#> 1          6 text/plain file18bf25b84395.txt
brass_document_reconcile(store = store)
#> $summary
#>   documents files orphans missing corrupt staging removed
#> 1         1     1       0       0       0       0       0
#> 
#> $orphans
#> character(0)
#> 
#> $missing
#> integer(0)
#> 
#> $corrupt
#> integer(0)
#> 
#> $removed
#> character(0)
#> 
brass_close()
```
