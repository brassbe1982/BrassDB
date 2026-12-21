# Start a new BRASS platform on BrassDB

Writes a working Shiny platform that already has what CAIMS needed
months to build: pools with a report budget, migrations, an audit log
with a hash chain, documents with an access rule and virus scanning,
background jobs and exports, outbox events, live screens, DuckDB
analytics, clinic scoping on PostgreSQL, a worker, tests, and the script
that builds its install pack. A small `notes` example shows each part in
use; replace it with the platform's own tables and modules.

## Usage

``` r
brass_new_platform(
  path,
  name,
  title = name,
  clinics = TRUE,
  processes = 3L,
  enterprise = NA,
  frontier = TRUE
)
```

## Arguments

- path:

  Folder to create. Must not exist, or be empty.

- name:

  Short lower-case name (letters, digits, `_`), used for the database,
  logins and services.

- title:

  Name shown to users.

- clinics:

  Scope the platform's tables by clinic on PostgreSQL.

- processes:

  App processes in the pack.

- enterprise:

  Sign in with BrassDB.enterprise: users, roles, permissions,
  authenticator codes, a session kept across a page reload, the
  administration screens (users, audit log, retention) and the
  operations cockpit, fed by the worker. `NA` (the default) when it is
  installed. Without it, the platform trusts a reverse proxy's header
  (`PLATFORM_TRUSTED_USER_HEADER`) or opens only on a developer's
  machine.

- frontier:

  With BRASS's bslib frontier build installed: also write the `checks/`
  folder and compile the theme's stylesheet into `bslib-precompiled/` (a
  few seconds). `FALSE` skips both.

## Value

The path, invisibly.

## Details

The interface follows the BRASS engineering standard: the frontier theme
from a `_brand.yml`, the app shell with dark mode, a strict content
security policy, a stylesheet compiled at build time, French and English
from one text table, times stored in UTC, the page built once per
language and served from memory, and modules kept apart from the
services that hold the rules and the SQL. The theme needs BRASS's bslib
frontier build; with bslib from CRAN the platform opens as a plain
Bootstrap 5 navbar page.

It runs at once on SQLite (`shiny::runApp(path)`), and on PostgreSQL
when the `BRASSDB_*` variables are set, as they are in a pack. With
BrassDB.enterprise, make the first administrator with
`Rscript admin.R create-admin <name>` in the platform's folder.

## Examples

``` r
p <- brass_new_platform(file.path(tempdir(), "pharmacie"), "pharmacie", "Pharmacie",
                        frontier = FALSE)
list.files(p, recursive = TRUE)
#>  [1] "R/access.R"                            
#>  [2] "R/db.R"                                
#>  [3] "R/i18n.R"                              
#>  [4] "R/mod_ask.R"                           
#>  [5] "R/mod_notes.R"                         
#>  [6] "R/mod_reports.R"                       
#>  [7] "R/svc_notes.R"                         
#>  [8] "R/theme.R"                             
#>  [9] "README.md"                             
#> [10] "VERSION"                               
#> [11] "_brand.yml"                            
#> [12] "admin.R"                               
#> [13] "app.R"                                 
#> [14] "checks/start_test_app.R"               
#> [15] "deploy/pack.R"                         
#> [16] "migrations/0001_brass_core.R"          
#> [17] "migrations/0002_notes.postgres.sql"    
#> [18] "migrations/0002_notes.sqlite.sql"      
#> [19] "migrations/0003_notes_live_and_scope.R"
#> [20] "migrations/0004_assistant.R"           
#> [21] "migrations/0005_brassdb_0_12.R"        
#> [22] "migrations/0006_enterprise.R"          
#> [23] "precompile.R"                          
#> [24] "tests/testthat.R"                      
#> [25] "tests/testthat/test-platform.R"        
#> [26] "worker.R"                              
```
