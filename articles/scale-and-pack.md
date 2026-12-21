# Scaling an app and shipping it as one pack

One R process runs one thing at a time, so one process per app (what
Shiny Server open source gives) caps how many users an app can serve,
whatever the database does. BrassDB 0.7.0 runs an app as several R
processes behind nginx, keeps their connections inside PostgreSQL’s
limit, lets their writers run side by side, and packs the whole stack
into one folder that installs offline.

## 1. Let writers run side by side

Code written for SQLite often numbers invoices with `MAX(number) + 1`.
That is safe on SQLite only because one writer gets in at a time, which
is what `sqlite_compat` pools copy with a database-wide lock. Find those
places first:

``` r

brass_scan_serial_patterns("path/to/app")
```

Replace each with a gap-free counter or a keyed lock:

``` r

brass_transaction(function() {
  n <- brass_next_number("invoice:2027")          # only invoice writers wait
  brass_execute("INSERT INTO invoices (number, total) VALUES (?, ?)", list(n, total))
})

brass_transaction(function() {
  brass_lock(paste0("patient:", patient_id))      # one patient's account at a time
  bal <- brass_query("SELECT balance FROM accounts WHERE id = ?", list(patient_id))$balance
  brass_execute("UPDATE accounts SET balance = ? WHERE id = ?", list(bal - amount, patient_id))
})
```

Then switch the lock off, by configuration only:

``` r

brass_config(sqlite_compat = TRUE, write_lock = "none")   # or BRASSDB_WRITE_LOCK=none
```

## 2. Keep reports away from payments

``` r

budget <- brass_pool_budget(app_processes = 4, max_connections = 100)
budget$summary
brass_workload_pools(brass_config(), budgets = budget$per_process)

# every brass_*() call inside runs on the report pool, with its own timeout
brass_with_workload("report", function() brass_query("SELECT ... big report ..."))
```

## 3. See every process

``` r

brass_runtime_start("caims")          # in each app process, after the pools open
brass_runtime_status("caims")         # one row per process, alive or not, with its metrics
brass_doctor(app = "caims", app_processes = 4, backup_dir = "/var/backups/caims")
```

## 4. Build the pack

``` r

brass_pack(
  app_dir = "caims", out_dir = "releases", app = "caims", version = "2027.02.1",
  processes = 4, max_connections = 100,
  local_packages = c("BrassDB_0.7.0.tar.gz", "bslib_0.12.0.9014.tar.gz"),
  worker = "tools/caims_worker.R"
)
```

Packages that are not on CRAN travel as source tarballs. Name them once
per build machine, as files or folders separated by `;`, and leave
`local_packages` out:

``` r

Sys.setenv(BRASSDB_LOCAL_PACKAGES = "D:/BRASS-tools/r-tarballs")   # or in .Renviron
brass_pack_local_packages()    # the newest BrassDB, bslib and BrassDB.enterprise tarballs found there
```

An app that uses the frontier build of bslib is refused without its
tarball, and a package installed in a newer version than CRAN’s is
reported, so a pack never ships CRAN’s bslib by accident.

nginx in the pack keeps each browser on one R process, compresses text,
tells browsers to keep the versioned scripts and stylesheets of R
packages for an hour and content-named files (the precompiled theme) for
good, and never lets a per-session file be cached. With `tls_cert` and
`tls_key` it listens with TLS and HTTP/2, sends HSTS and marks the
routing cookie `Secure`.

The folder `releases/caims-2027.02.1/` then holds everything. With
Docker, run `docker/build-images.sh` once on a machine with internet,
carry the folder to the server, and run `sudo docker/install.sh` there.
Without Docker, on Ubuntu 24.04 with R, PostgreSQL and nginx installed,
run `sudo systemd/install.sh`. Both generate the passwords on the
server, create the owner, app and backup logins, run the migrations,
start the processes and end with
[`brass_doctor()`](https://brassbe1982.github.io/BrassDB/reference/brass_doctor.md).
`PACK.md` in the folder has the upgrade and rollback steps.
