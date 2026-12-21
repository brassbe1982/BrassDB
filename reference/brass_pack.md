# Build one install pack for a Shiny platform and its data stack

Produces a folder that installs the whole platform on a clean customer
server with one command and no internet: the app, every R package it
needs (as source, installed from a local repository), BrassDB,
PostgreSQL with least-privilege logins, `processes` R processes behind
nginx with sticky sessions, an optional job worker, nightly backups of
the database and of the document files, optional recovery to a point in
time, and a
[`brass_doctor()`](https://brassbe1982.github.io/BrassDB/reference/brass_doctor.md)
check at the end. Upgrades back up first, migrate, and restart the app
processes one at a time; a rollback script returns to the previous
release.

## Usage

``` r
brass_pack(
  app_dir,
  out_dir,
  app,
  version,
  processes = 4L,
  max_connections = 100L,
  packages = NULL,
  local_packages = brass_pack_local_packages(),
  download = TRUE,
  worker = NULL,
  http_port = 80L,
  tls_cert = NULL,
  tls_key = NULL,
  memory_max = "2G",
  document_root = NULL,
  backup_keep_days = 14L,
  pitr = FALSE,
  base_backup_days = 7L,
  base_keep = 2L,
  pg_settings = NULL,
  extra_env = character(),
  r_version = paste(R.version$major, R.version$minor, sep = "."),
  pg_version = "16",
  nginx_version = "1.27",
  repos = getOption("repos"),
  max_per_process = 12L
)
```

## Arguments

- app_dir:

  Folder of the Shiny app (holding `app.R`, or `ui.R` and `server.R`).

- out_dir:

  Folder the pack is written in, as `<app>-<version>/`.

- app:

  Short lower-case name, used for logins, the database, units and
  folders.

- version:

  Release label, for example `"2027.01.1"`.

- processes:

  Number of R processes serving the app.

- max_connections:

  PostgreSQL `max_connections` on the server.

- packages:

  CRAN packages the app needs. `NULL`: found by scanning the app's R
  files for [`library()`](https://rdrr.io/r/base/library.html),
  [`require()`](https://rdrr.io/r/base/library.html) and `pkg::`.

- local_packages:

  Paths of source tarballs to ship as they are (BrassDB itself, forks
  such as BRASS's bslib frontier build). They win over CRAN versions.
  The default,
  [`brass_pack_local_packages()`](https://brassbe1982.github.io/BrassDB/reference/brass_pack_local_packages.md),
  reads the option `brassdb.local_packages` or `BRASSDB_LOCAL_PACKAGES`,
  so a build machine names its tarballs once. An app that uses the
  frontier build of bslib is refused without that tarball: CRAN's bslib
  would install and the app would not start.

- download:

  `TRUE` to download the CRAN packages and their dependencies into the
  pack now (needs internet on the build machine). `FALSE` writes the
  list only (`r-packages/cran.txt`), for a later download.

- worker:

  Path, relative to the app folder, of a job worker script (see
  [`brass_job_worker()`](https://brassbe1982.github.io/BrassDB/reference/brass_job_worker.md)),
  or `NULL` for none.

- http_port:

  Port nginx listens on.

- tls_cert, tls_key:

  Certificate and key paths on the server; when both are given nginx
  listens with TLS on `http_port` (both targets; Docker mounts the two
  files into the nginx container read-only).

- memory_max:

  Memory limit per app process (systemd `MemoryMax`).

- document_root:

  Folder of the document store on the server (native target).

- backup_keep_days:

  Days of daily backups kept.

- pitr:

  `TRUE` for recovery to a point in time: log archiving, base backups,
  pruning and a restore script on both targets.

- base_backup_days, base_keep:

  Days between base backups, and how many are kept: recovery reaches
  back about `base_backup_days` x (`base_keep` - 1) days at least.

- pg_settings:

  Named PostgreSQL settings for the server, for example from
  [`brass_pg_settings()`](https://brassbe1982.github.io/BrassDB/reference/brass_pg_settings.md):
  `-c` options for the Docker database, a `conf.d` file on the native
  target.

- extra_env:

  Named character vector of extra environment settings for the app (no
  secrets: those go in the server's env file after install).

- r_version, pg_version, nginx_version:

  Image versions for the Docker target.

- repos:

  CRAN mirror for `download = TRUE`.

- max_per_process:

  Most connections one app process may hold, passed to
  [`brass_pool_budget()`](https://brassbe1982.github.io/BrassDB/reference/brass_pool_budget.md).

## Value

The pack folder, invisibly.

## Details

Two targets come from the same pack:

- `docker/`: Docker Compose. `docker/build-images.sh` (on the build
  machine, once, with internet) builds and saves the images to
  `images.tar`; `docker/install.sh` loads and starts them on the server.

- `systemd/`: native Ubuntu services (`<app>@<port>.service`, a target,
  nginx, a backup timer). Needs R, PostgreSQL and nginx from Ubuntu's
  own packages; R packages come from the pack.

Connection budgets come from
[`brass_pool_budget()`](https://brassbe1982.github.io/BrassDB/reference/brass_pool_budget.md):
`BRASSDB_POOL_MAX` is set for every process so `processes` x pools fit
`max_connections`.

Backups: a `pg_dump` every night, kept `backup_keep_days` days, and a
copy of new document files, both in `/var/backups/<app>`. With
`pitr = TRUE` the database also archives its log (compressed) and takes
a base backup every `base_backup_days` days; the newest `base_keep` are
kept with the log they need, older ones are pruned, and
`restore.sh "<UTC time>"` (or `restore.sh latest`) puts the database
back to that moment. `offsite.sh <folder>` writes an encrypted copy for
another disk. Analytics extracts are not backed up: they are rebuilt
from the database (`brass_analytics_refresh(full = TRUE)`).

Secrets are never in the pack: install scripts generate the passwords on
the server, and `rotate-passwords.sh` changes them later. Files that
look like data or secrets (`*.db`, `*.sqlite`, `.Renviron`, `.env`,
`*secret*`, `data/`, `.git/`, `renv/library/`, `rsconnect/`, and the
test sign-in and results of the checks, `checks/.login` and
`checks/out/`) are left out of the copy of the app.

## Examples

``` r
if (FALSE) { # interactive()
app <- brass_new_platform(file.path(tempdir(), "notes"), "notes", "Notes", frontier = FALSE)
brass_pack(app, file.path(tempdir(), "notes-pack"), app = "notes", version = "0.1.0")
}
```
