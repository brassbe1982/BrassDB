# Starting a new platform

CAIMS took months to gain what a hospital system needs around its data:
safe transactions, an audit trail, documents, background work, backups,
clinic separation, a server install.
[`brass_new_platform()`](https://brassbe1982.github.io/BrassDB/reference/brass_new_platform.md)
gives the next BRASS platform all of it on day one.

``` r

library(BrassDB)
brass_new_platform("~/projects/pharmacie", "pharmacie", "Pharmacie Centrale")
```

Open the folder in RStudio or Positron and run
[`shiny::runApp()`](https://rdrr.io/pkg/shiny/man/runApp.html). With no
settings it uses SQLite in `data/`; `Rscript worker.R` in a second
terminal runs exports, the audit sealer and analytics refreshes;
`Rscript tests/testthat.R` runs its tests.

## What is in the folder

| File | Holds |
|----|----|
| `app.R` | the page, built once per language, and the wiring of two example modules |
| `_brand.yml`, `R/theme.R` | the brand; the frontier theme, the app shell with dark mode, the page cache |
| `precompile.R`, `bslib-precompiled/` | the stylesheet, compiled at build time |
| `R/i18n.R` | every text a user reads, in French and English; the language of a visit |
| `R/access.R` | who the user is (a placeholder to replace) and who may open a document |
| `R/db.R` | pools (interactive and report), document rules, analytics |
| `R/svc_notes.R` | the rules and the SQL: a write with its audit row and outbox event, times in UTC |
| `R/mod_notes.R` | a live list |
| `R/mod_reports.R` | a DuckDB table and an Excel export as a job |
| `checks/` | `start_test_app.R` starts the app on a throwaway test database; the accessibility sweep and the secrets guard are written by the frontier build |
| `R/access.R`, `admin.R` | sign-in: BrassDB.enterprise’s users, roles and screens, or a signing-in proxy; the first administrator |
| `worker.R` | jobs, outbox events, audit sealing, extract refresh, document check, and the operations runner with BrassDB.enterprise |
| `migrations/` | BrassDB’s tables, the example table, its live trigger, and the clinic scope of the example table and of documents, jobs and events |
| `deploy/pack.R` | builds the offline install pack |
| `tests/` | a smoke test of all of the above |

Replace the `notes` example with the platform’s own tables (migrations
numbered after 0006) and modules.

## Sign-in

With BrassDB.enterprise installed,
[`brass_new_platform()`](https://brassbe1982.github.io/BrassDB/reference/brass_new_platform.md)
makes a platform that signs people in with it (`enterprise = NA`, the
default, means “when it is installed”). The sign-in screen covers the
page until someone has signed in, and the modules start only then; a
page reload keeps the session; the Users, Audit log, Retention and
Operations screens are shown to those who hold their permission; the
worker feeds the cockpit and sends alerts. Make the first administrator
with `Rscript admin.R create-admin <name>`; the enterprise package’s
vignette “Administrator guide” goes on from there.

Without it, a server (PostgreSQL) refuses everyone unless a reverse
proxy that signs people in passes the user name in the header named by
`PLATFORM_TRUSTED_USER_HEADER`. On a developer’s machine (SQLite) the
page opens for the developer.

## The interface

The theme needs BRASS’s bslib frontier build. When it is installed,
[`brass_new_platform()`](https://brassbe1982.github.io/BrassDB/reference/brass_new_platform.md)
also writes `checks/` and compiles the stylesheet; after a change to
`_brand.yml` or `R/theme.R`, run `Rscript precompile.R` again. With
bslib from CRAN the platform opens as a plain Bootstrap 5 navbar page,
for a first look only.

Measured on the reference platform (one R process, a 4-core laptop): the
first page of a new process took 8.9 s when the stylesheet was compiled
at run time and 1.5 s with it precompiled; a page served from the
per-language cache took 6 ms, against about 110 ms when it was built for
every visit; the lean stylesheet is 257 KB instead of 350 KB.

A visitor’s language comes from `?lang=` in the address, then their
earlier choice (a cookie), then the browser’s languages, then
`PLATFORM_LANG`. Add a language in `R/i18n.R`: its code, and one text
per key.

## The audit chain

Every
[`brass_audit()`](https://brassbe1982.github.io/BrassDB/reference/brass_audit.md)
row is sealed by the worker into a hash chain. If anyone edits, deletes
or inserts a sealed row,
[`brass_audit_verify()`](https://brassbe1982.github.io/BrassDB/reference/brass_audit_chain_setup.md)
reports where:

``` r

brass_audit_verify()
#> $ok  FALSE
#> $first_bad_seq  1284
#> $problem  "row 1284 (audit id 1290) does not match its hash: it was changed, or a row before it was"
```

Someone able to rewrite the whole table could recompute the chain, so
each seal also records the chain head; set `BRASSDB_AUDIT_ANCHOR_FILE`
to a file on the backup disk and `brass_audit_verify(anchor_file = )`
proves the database still holds what was sealed. On the server, the app
login cannot update or delete audit rows at all.

## Documents: scanning and access

``` r

brass_document_policy(
  scan = brass_scan_clamav(),          # apt install clamav-daemon
  access = function(doc, actor, action) {
    identical(actor$username, doc$created_by) ||
      (action == "read" && "records" %in% actor$roles)
  })
```

A file that ClamAV flags, or that cannot be scanned, never becomes a
document. A user the rule refuses gets `brassdb_document_forbidden`.

## Exports

``` r

job <- brass_export("SELECT * FROM invoices WHERE year = ?", list(2027),
                    format = "xlsx", name = "factures 2027")
brass_export_result(job)   # status, then document_id once the worker is done
```

The export runs as the user who asked, in their clinic, on the report
pool, and is kept in the document store with its checksum.

## Shipping it

``` r

# from the platform folder, with the BrassDB tarball beside it
system("Rscript deploy/pack.R 0.1.0 ../BrassDB_0.9.0.tar.gz")
```

The pack installs on a clean server with Docker Compose or systemd, as
in the vignette “Scaling an app and shipping it as one pack”. A platform
that signs in with BrassDB.enterprise needs its tarball too:
`Rscript deploy/pack.R 0.1.0 ../BrassDB_x.y.z.tar.gz ../BrassDB.enterprise_x.y.z.tar.gz`.
