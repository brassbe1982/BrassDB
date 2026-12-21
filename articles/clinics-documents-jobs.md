# Clinics, documents and background jobs

## Several sites in one database

One customer has one database. When it has several sites, each site’s
rows carry a `clinic_id`. On PostgreSQL the scope is a row-level
security policy, so it holds for every query the app sends, joins and
aggregates included. It fails closed: a connection with no clinic set
sees no rows, and an insert without a clinic is refused.

``` r

# the app's pool, with a login that does NOT own the tables
brass_pool(brass_config("postgres", dbname = "caims", user = "caims_app", clinic_id = 1))

# once, as the owner (in a migration): add the column and the policy
brass_clinic_scope(c("patients", "invoices"), existing = 1)

brass_query("SELECT COUNT(*) FROM patients")                       # clinic 1 only
brass_with_clinic(2, function() brass_query("SELECT COUNT(*) FROM patients"))
brass_core_scope()                                                 # BrassDB's documents, jobs and events too
brass_clinic_status()                                              # which tables are scoped
```

The owner and superusers bypass the policy, so migrations and restores
see everything. Backups and reports across sites use a login with
`BYPASSRLS`. On SQLite there is no row-level security: the column is
added and the app filters by
[`brass_clinic_id()`](https://brassbe1982.github.io/BrassDB/reference/brass_with_clinic.md).
Customers with several sites run on PostgreSQL.

## Document store

Uploaded files go to a content-addressed store. Each file is named by
its SHA-256, its type is checked from its first bytes rather than from
its name, and the hash is checked again on every read. Metadata lives in
the `brass_documents` table.

``` r

library(BrassDB)
path <- tempfile(fileext = ".db")
brass_pool(brass_config("sqlite", path = path))
options(brassdb.document_root = file.path(tempdir(), "store"))
brass_document_setup()

f <- tempfile(fileext = ".txt")
writeLines("Résultat d'analyse : normal", f)
d <- brass_document_put(f, original_name = "resultat.txt", category = "lab",
                        owner_type = "patient", owner_id = 1)
brass_document_info(d$id)[, c("id", "original_name", "mime_type", "size_bytes")]
#>   id original_name  mime_type size_bytes
#> 1  1  resultat.txt text/plain         29
out <- brass_document_get(d$id, dest = tempfile())
readLines(out)
#> [1] "Résultat d'analyse : normal"
```

A file is written to staging, moved to its final place, and only then is
its row committed. If the process dies in between, the store holds a
file without a row. `brass_document_reconcile(fix = TRUE)`, run nightly,
removes such orphans and reports missing or damaged files.

``` r

brass_document_reconcile()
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
```

## Background jobs

Work that takes more than a second or two (a backup, a report, sending
messages) runs in a worker process, not in a user’s Shiny session.

``` r

brass_job_setup()
id <- brass_job_submit("add", list(a = 2, b = 3))
brass_job_worker(list(add = function(p, job) p$a + p$b), idle_exit = 0)
brass_job_status(id)$status
#> [1] "done"
brass_job_result(id)
#> [1] 5
```

On PostgreSQL several workers can share the queue: each job is claimed
with `FOR UPDATE SKIP LOCKED`, so it runs exactly once. A failed job is
retried up to its `max_attempts`, and a job whose worker died is put
back in the queue. On a server, run the worker as a service (CAIMS ships
a systemd unit).
