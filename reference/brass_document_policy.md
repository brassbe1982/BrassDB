# Scan and access rules for documents

Two functions an app or a platform sets once, at start-up, that every
document call then obeys.

## Usage

``` r
brass_document_policy(scan = NULL, access = NULL)
```

## Arguments

- scan, access:

  Functions as above, or `NULL` for none.

## Value

The previous rules, invisibly, so a test can put them back.

## Details

`scan(path, info)` runs on each upload after it is copied into the
store's staging folder and before it becomes a document. It returns
`TRUE` for a clean file, or `FALSE` or a text reason to refuse it. An
error refuses the file too: a scanner that cannot run must not let files
through.
[`brass_scan_clamav()`](https://brassbe1982.github.io/BrassDB/reference/brass_scan_clamav.md)
makes one from ClamAV.

`access(doc, actor, action)` runs before
[`brass_document_get()`](https://brassbe1982.github.io/BrassDB/reference/brass_document_put.md)
and
[`brass_document_delete()`](https://brassbe1982.github.io/BrassDB/reference/brass_document_put.md):
`doc` is the document's row, `actor` the current
[`brass_actor()`](https://brassbe1982.github.io/BrassDB/reference/brass_with_actor.md)
(or `NULL`), `action` is `"read"`, `"delete"` or `"purge"`. It returns
`TRUE` to allow. Clinic scoping still applies first; this decides, for
example, that only the treating doctor and the medical records office
open a lab result.

## Examples

``` r
old <- brass_document_policy(
  access = function(doc, actor, action) action == "read" || identical(actor$username, "admin"))
brass_document_policy(old$scan, old$access)
```
