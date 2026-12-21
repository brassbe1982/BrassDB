# {{title}}

A BRASS platform made with `BrassDB::brass_new_platform()` (BrassDB {{brassdb_version}}).

## Run it

In RStudio or Positron, open this folder and run `shiny::runApp()`. With no
settings it uses SQLite in `data/`, applies `migrations/` and stores
documents and extracts in `data/`. Start the worker in a second terminal with
`Rscript worker.R` for exports, the audit sealer and analytics refresh.

Tests: `Rscript tests/testthat.R`.

## What is already in place

| Part | Where |
|---|---|
| Frontier theme from the brand file, app shell, dark mode, strict content security policy | `_brand.yml`, `R/theme.R` |
| Stylesheet compiled at build time | `precompile.R`, `bslib-precompiled/` |
| Two languages (French, English), chosen per visitor; add more in one file | `R/i18n.R` |
| The page built once per language and served from memory | `R/theme.R` (`platform_ui`) |
| Times stored in UTC, shown in the platform's time zone (`PLATFORM_TZ`) | `R/svc_notes.R` |
| Modules that show, services that hold the rules and the SQL | `R/mod_*.R`, `R/svc_*.R` |
| Pools with a separate report budget | `R/db.R` |
| Audit log with a hash chain, sealed by the worker | `migrations/0001_brass_core.R`, `worker.R` |
| Documents with an access rule, and ClamAV on the server | `R/db.R`, `R/access.R` |
| Jobs and exports (CSV, Excel, Parquet) | `R/mod_reports.R`, `worker.R` |
| Outbox events | `R/svc_notes.R` (`brass_emit`), `worker.R` |
| Live screens | `R/mod_notes.R` (`brass_live_query`) |
| Analytics on DuckDB | `R/db.R`, `R/svc_notes.R` |
| Clinic (site) scoping on PostgreSQL, for the platform's tables and for documents, jobs and events | `migrations/0003_notes_live_and_scope.R` |
| Accessibility and secrets checks, on a throwaway test database | `checks/start_test_app.R`; the rest of `checks/` is written when the frontier build is installed |
| Install pack for the server | `deploy/pack.R` |
| Sign-in, administration screens and operations cockpit (BrassDB.enterprise) | `R/access.R`, `admin.R`, `migrations/0006_enterprise.R`, `worker.R` |

The theme needs BRASS's bslib frontier build. With bslib from CRAN the
platform still opens, as a plain navbar page, for a first look only.

Replace the `notes` example with the platform's tables (new migrations,
numbered after 0006) and modules.

## Sign-in

Made with BrassDB.enterprise installed (or `enterprise = TRUE`), the
platform signs people in with it: users, roles and permissions, password
rules, authenticator codes for the roles that need them, a session kept
across a page reload, and the Users, Audit log, Retention and Operations
screens, each shown to those who hold its permission (`R/access.R`). The
worker feeds the Operations cockpit (history, alerts). Make the first
administrator with `Rscript admin.R create-admin <name>`; it prints a
temporary password that must be changed at the first sign-in. Roles to
start from (staff, records, auditor, dpo, operator) come from
`migrations/0006_enterprise.R`.

Without BrassDB.enterprise, the platform opens on a developer's machine
(SQLite) only. On a server it needs a reverse proxy that signs people in
and passes the user name in the header named by
`PLATFORM_TRUSTED_USER_HEADER`; with neither, it refuses everyone.

## After a change to the brand or the theme

`Rscript precompile.R`, then the tests, then commit `bslib-precompiled/`.

## Ship it

`Rscript deploy/pack.R 0.1.0` writes `../{{name}}-0.1.0/`, an offline install
pack: see its `PACK.md`. Upgrades: a new pack, then `upgrade.sh`. The pack
script needs the source tarballs of BrassDB, of the bslib frontier build and,
when the platform signs in with it, of BrassDB.enterprise: see the top of
`deploy/pack.R`.

The pack sets `BRASSDB_CLINIC_ID` (from `PACK_CLINIC_ID`, 1 by default):
with clinic scoping, a server with no clinic refuses every write to scoped
tables. A server shared by several clinics gives each clinic's users their
clinic with `brass_with_clinic()` at login instead.
