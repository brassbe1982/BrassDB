make_app <- function() {
  d <- withr::local_tempdir(.local_envir = parent.frame())
  writeLines(c("library(shiny)", "library(bslib)", "x <- DT::datatable", "ui <- fluidPage()",
               "server <- function(input, output) {}", "shinyApp(ui, server)"), file.path(d, "app.R"))
  dir.create(file.path(d, "data")); writeLines("x", file.path(d, "data", "live.db"))
  dir.create(file.path(d, "config")); writeLines("k", file.path(d, "config", ".caims_secret"))
  writeLines("K=1", file.path(d, ".Renviron"))
  dir.create(file.path(d, "migrations")); writeLines("# m", file.path(d, "migrations", "0001_init.R"))
  dir.create(file.path(d, "tools")); writeLines("BrassDB::brass_job_worker(list())", file.path(d, "tools", "worker.R"))
  dir.create(file.path(d, "checks", "out"), recursive = TRUE)
  writeLines(c("tester", "pw"), file.path(d, "checks", ".login")); writeLines("{}", file.path(d, "checks", "out", "results.json"))
  writeLines("# guard", file.path(d, "checks", "guard.R"))
  d
}

test_that("brass_pack writes a complete pack without data or secrets", {
  app <- make_app()
  out <- withr::local_tempdir()
  pack <- brass_pack(app, out, app = "demo", version = "1.0.0", processes = 3, max_connections = 60,
                     download = FALSE, worker = "tools/worker.R", extra_env = c(DEMO_MODE = "on"))
  expect_true(dir.exists(pack))
  files <- list.files(pack, recursive = TRUE, all.files = TRUE)
  # app copied without data or secrets
  expect_true("app/app.R" %in% files)
  expect_true("app/migrations/0001_init.R" %in% files)
  expect_false(any(grepl("live\\.db|caims_secret|\\.Renviron", files)))
  expect_true("app/checks/guard.R" %in% files)
  expect_false(any(grepl("checks/\\.login|checks/out", files)))            # the test sign-in and the sweep's results stay behind
  # every template rendered
  txt <- unlist(lapply(file.path(pack, files[!grepl("^app/", files)]), readLines, warn = FALSE))
  left <- regmatches(txt, gregexpr("\\{\\{[a-z_]+\\}\\}", txt))
  expect_length(unlist(left), 0)
  # packages found by scanning the app
  cran <- readLines(file.path(pack, "r-packages", "cran.txt"))
  expect_true(all(c("shiny", "bslib", "DT", "BrassDB") %in% cran) || all(c("shiny", "bslib", "DT") %in% cran))
  # the worker follows the release on upgrade and rollback, and has no web health check
  for (f in c("upgrade.sh", "rollback.sh")) expect_true(any(grepl("up -d --no-deps worker", readLines(file.path(pack, "docker", f)), fixed = TRUE)), info = f)
  cmp <- readLines(file.path(pack, "docker", "compose.yaml"))
  expect_true(any(grepl("disable: true", cmp[seq(grep("^  worker:", cmp), length(cmp))], fixed = TRUE)))
  inst <- readLines(file.path(pack, "systemd", "install.sh"))
  expect_true(any(grepl("systemctl restart demo-worker.service", inst, fixed = TRUE)))
  expect_true(any(grepl("systemctl start demo-backup.service", inst, fixed = TRUE)))
  # three processes in compose, nginx and systemd
  compose <- readLines(file.path(pack, "docker", "compose.yaml"))
  expect_equal(sum(grepl("^  app[0-9]+:$", compose)), 3L)
  expect_true(any(grepl("^  worker:$", compose)))
  expect_true(any(grepl("max_connections=60", compose)))
  # no log archive that nothing prunes and nothing can replay
  expect_false(any(grepl("archive_mode|/wal", compose)))
  expect_false(any(grepl("^  wal:$", compose)))
  expect_true(any(grepl("Recovery is to the newest nightly backup", readLines(file.path(pack, "PACK.md")), fixed = TRUE)))
  expect_true(any(grepl("DEMO_MODE: \"on\"", compose, fixed = TRUE)))
  ng <- readLines(file.path(pack, "systemd", "nginx.conf"))
  expect_equal(sum(grepl("server 127\\.0\\.0\\.1:383[89]|server 127\\.0\\.0\\.1:3840", ng)), 3L)
  expect_true(any(grepl("hash \\$brass_route consistent", ng)))
  expect_equal(sum(grepl("server app[0-9]:3838", readLines(file.path(pack, "docker", "nginx.conf")))), 3L)
  inst <- readLines(file.path(pack, "systemd", "install.sh"))
  expect_true(any(grepl("demo@3838.service demo@3839.service demo@3840.service", inst, fixed = TRUE)))
  expect_true(any(grepl("DEMO_MODE=on", inst, fixed = TRUE)))
  expect_true(file.exists(file.path(pack, "systemd", "worker.service")))
  meta <- read.dcf(file.path(pack, "pack.dcf"))
  expect_equal(meta[, "Processes"], c(Processes = "3"))
  expect_true(file.exists(file.path(pack, "PACK.md")))
  # Windows keeps no executable bit: PACK.md says to chmod the scripts on the server
  if (.Platform$OS.type != "windows") expect_true(file.access(file.path(pack, "docker", "install.sh"), 1) == 0)
  # the docker upgrade script keeps Docker's own template syntax
  expect_true(any(grepl("{{.State.Health.Status}}", readLines(file.path(pack, "docker", "upgrade.sh")), fixed = TRUE)))
})

test_that("brass_pack refuses bad names, missing apps and an existing pack", {
  app <- make_app()
  out <- withr::local_tempdir()
  expect_error(brass_pack(app, out, app = "Demo App", version = "1"), class = "brassdb_config")
  expect_error(brass_pack(app, out, app = "demo", version = "1 0"), class = "brassdb_config")
  expect_error(brass_pack(withr::local_tempdir(), out, app = "demo", version = "1", download = FALSE), class = "brassdb_config")
  expect_error(brass_pack(app, out, app = "demo", version = "1", download = FALSE, worker = "nope.R"), class = "brassdb_config")
  brass_pack(app, out, app = "demo", version = "1", download = FALSE)
  expect_error(brass_pack(app, out, app = "demo", version = "1", download = FALSE), class = "brassdb_config")
})

test_that("TLS settings reach the native nginx config", {
  app <- make_app()
  out <- withr::local_tempdir()
  pack <- brass_pack(app, out, app = "demo", version = "2", processes = 2, download = FALSE,
                     http_port = 443, tls_cert = "/etc/ssl/demo.crt", tls_key = "/etc/ssl/demo.key")
  ng <- readLines(file.path(pack, "systemd", "nginx.conf"))
  # default_server: Ubuntu's own default site must not answer instead of the app
  expect_true(any(grepl("listen 443 ssl http2 default_server;", ng, fixed = TRUE)))
  inst <- readLines(file.path(pack, "systemd", "install.sh"))
  expect_true(any(grepl("rm -f /etc/nginx/sites-enabled/default", inst, fixed = TRUE)))
  expect_true(any(grepl("does not serve the app", inst, fixed = TRUE)))
  expect_true(any(grepl("ssl_certificate /etc/ssl/demo.crt;", ng, fixed = TRUE)))
  # over TLS: the routing cookie is Secure, and every location sends HSTS
  expect_true(any(grepl("brass_route=$brass_route; Path=/; HttpOnly; Secure; SameSite=Lax", ng, fixed = TRUE)))
  expect_equal(sum(grepl("Strict-Transport-Security", ng, fixed = TRUE)), sum(grepl("^\\s*location ", ng)))
  # the Docker nginx serves TLS too, with the certificate mounted read-only
  dk <- readLines(file.path(pack, "docker", "nginx.conf"))
  expect_true(any(grepl("listen 443 ssl http2;", dk, fixed = TRUE)))
  expect_true(any(grepl("ssl_certificate_key /etc/nginx/tls/key.pem;", dk, fixed = TRUE)))
  expect_true(any(grepl("HttpOnly; Secure; SameSite=Lax", dk, fixed = TRUE)))
  cmp <- readLines(file.path(pack, "docker", "compose.yaml"))
  expect_true(any(grepl("/etc/ssl/demo.key:/etc/nginx/tls/key.pem:ro", cmp, fixed = TRUE)))
  expect_false(file.exists(file.path(pack, "systemd", "worker.service")))
})

test_that("local tarballs are renamed to Package_Version in the pack", {
  app <- make_app()
  src <- withr::local_tempdir()
  dir.create(file.path(src, "mypkg"))
  writeLines(c("Package: mypkg", "Version: 1.2.3", "Title: x", "Imports: jsonlite"), file.path(src, "mypkg", "DESCRIPTION"))
  tb <- file.path(src, "weird-name.tar.gz")
  withr::with_dir(src, utils::tar(basename(tb), "mypkg", compression = "gzip"))
  out <- withr::local_tempdir()
  pack <- brass_pack(app, out, app = "demo", version = "3", download = FALSE, local_packages = tb)
  expect_true(file.exists(file.path(pack, "r-packages", "local", "mypkg_1.2.3.tar.gz")))
  expect_identical(readLines(file.path(pack, "r-packages", "local", "ORDER")), "mypkg_1.2.3.tar.gz")
  expect_identical(unname(tools::md5sum(file.path(pack, "r-packages", "local", "mypkg_1.2.3.tar.gz"))), unname(tools::md5sum(tb)))
  expect_true(any(grepl("--cran-only", readLines(file.path(pack, "docker", "Dockerfile")), fixed = TRUE)))
  expect_true(any(grepl("BRASSDB_ANALYTICS_DIR: /analytics", readLines(file.path(pack, "docker", "compose.yaml")), fixed = TRUE)))
  expect_true("jsonlite" %in% readLines(file.path(pack, "r-packages", "cran.txt")))
  expect_false("mypkg" %in% readLines(file.path(pack, "r-packages", "cran.txt")))
})

test_that("own packages install after those they need, whatever order they were given in, and the pack keeps a secret key", {
  app <- make_app()
  src <- withr::local_tempdir()
  mk <- function(name, imports) {
    dir.create(file.path(src, name))
    writeLines(c(paste("Package:", name), "Version: 1.0", "Title: x", paste("Imports:", imports)), file.path(src, name, "DESCRIPTION"))
    tb <- file.path(src, paste0(name, ".tar.gz")); withr::with_dir(src, utils::tar(basename(tb), name, compression = "gzip")); tb
  }
  base <- mk("basepkg", "jsonlite"); top <- mk("toppkg", "basepkg, jsonlite"); mid <- mk("midpkg", "basepkg")
  expect_identical(basename(BrassDB:::pack_local_order(c(top, mid, base))), c("basepkg.tar.gz", "toppkg.tar.gz", "midpkg.tar.gz"))
  pack <- brass_pack(app, withr::local_tempdir(), app = "demo", version = "3", download = FALSE, local_packages = c(top, base))
  expect_identical(readLines(file.path(pack, "r-packages", "local", "ORDER")), c("basepkg_1.0.tar.gz", "toppkg_1.0.tar.gz"))
  expect_true(any(grepl("BRASSDB_SECRET_KEY=@SECRET@", readLines(file.path(pack, "docker", "env.template")), fixed = TRUE)))
  expect_true(any(grepl("@SECRET@/$(openssl rand -hex 32)", readLines(file.path(pack, "docker", "install.sh")), fixed = TRUE)))
  expect_true(any(grepl("BRASSDB_SECRET_KEY: ${BRASSDB_SECRET_KEY:-}", readLines(file.path(pack, "docker", "compose.yaml")), fixed = TRUE)))
  expect_true(any(grepl("^grep -q '\\^BRASSDB_SECRET_KEY=", readLines(file.path(pack, "docker", "upgrade.sh")))))
  expect_true(any(grepl("BRASSDB_SECRET_KEY=$(openssl rand -hex 32)", readLines(file.path(pack, "systemd", "install.sh")), fixed = TRUE)))
  expect_true(any(grepl("BRASSDB_SECRET_KEY", readLines(file.path(pack, "systemd", "upgrade.sh")), fixed = TRUE)))
})

test_that("apps that use brass_analytics() get duckdb in their pack", {
  d <- withr::local_tempdir()
  writeLines(c("library(shiny)", "r <- brass_analytics('SELECT 1')"), file.path(d, "app.R"))
  expect_true("duckdb" %in% BrassDB:::pack_detect_packages(d))
  writeLines("library(shiny)", file.path(d, "app.R"))
  expect_false("duckdb" %in% BrassDB:::pack_detect_packages(d))
})

test_that("apps that use brass_chat() get querychat, and ggsql for charts", {
  d <- withr::local_tempdir()
  writeLines(c("library(shiny)", "qc <- brass_chat('visits')"), file.path(d, "app.R"))
  p <- BrassDB:::pack_detect_packages(d)
  expect_true(all(c("querychat", "yaml", "S7") %in% p))
  expect_false("ggsql" %in% p)
  writeLines(c("qc <- brass_chat('visits', privacy = FALSE, tools = c('update', 'visualize'))"), file.path(d, "app.R"))
  expect_true("ggsql" %in% BrassDB:::pack_detect_packages(d))
})

test_that("pack files have LF line endings on every platform", {
  app <- make_app()
  out <- withr::local_tempdir()
  pack <- brass_pack(app, out, app = "demo", version = "4", download = FALSE, worker = "tools/worker.R")
  files <- list.files(pack, recursive = TRUE, full.names = TRUE)
  files <- files[!grepl("/app/|\\.tar\\.gz$", files)]
  has_cr <- vapply(files, function(f) any(readBin(f, "raw", file.size(f)) == as.raw(13L)), logical(1))
  expect_identical(unname(files[has_cr]), character())
  expect_true(any(grepl("install\\.sh$", files)))
})

test_that("brass_pack works when the output path holds regular expression characters", {
  app <- make_app()
  out <- file.path(withr::local_tempdir(), "rel (1)+[x]")
  dir.create(out)
  pack <- brass_pack(app, out, app = "demo", version = "5", download = FALSE)
  expect_true(file.exists(file.path(pack, "PACK.md")))
  # the app's own files are copied as they are, never rendered as templates
  writeLines("x <- '{{app}}'", file.path(app, "keep.R"))
  pack2 <- brass_pack(app, out, app = "demo", version = "6", download = FALSE)
  expect_identical(readLines(file.path(pack2, "app", "keep.R")), "x <- '{{app}}'")
})

test_that("nginx caches versioned static files and never per-session files", {
  app <- make_app()
  out <- withr::local_tempdir()
  pack <- brass_pack(app, out, app = "demo", version = "3", processes = 2, download = FALSE)
  for (target in c("systemd", "docker")) {
    ng <- readLines(file.path(pack, target, "nginx.conf"))
    expect_false(any(grepl("{{", ng, fixed = TRUE)), info = target)
    expect_true(any(grepl("location ^~ /session/", ng, fixed = TRUE)))
    expect_true(any(grepl("no-store", ng, fixed = TRUE)))
    expect_true(any(grepl("max-age=31536000, immutable", ng, fixed = TRUE)))
    expect_true(any(grepl("max-age=3600", ng, fixed = TRUE)))
    expect_false(any(grepl("Secure", ng)))                       # no TLS given: a Secure cookie would never be sent
    # every location passes the host and the client address on
    expect_equal(sum(grepl("proxy_set_header Host $http_host;", ng, fixed = TRUE)), sum(grepl("^\\s*location ", ng)))   # with its port
    # the patterns pick the right addresses
    rx <- function(i) sub("^\\s*location ~ \"(.*)\" \\{$", "\\1", grep("location ~ ", ng, value = TRUE, fixed = TRUE)[i])
    hashed <- rx(1); versioned <- rx(2)
    expect_true(grepl(hashed, "/bootstrap-5.3.9/bslib-70736d96151b2dc85cdc4ef163eab0e6.min.css", perl = TRUE))
    expect_false(grepl(hashed, "/bootstrap-5.3.9/bootstrap.min.css", perl = TRUE))
    expect_true(grepl(versioned, "/shiny-javascript-1.14.0/shiny.min.js", perl = TRUE))
    expect_true(grepl(versioned, "/bslib-component-js-0.12.0.9014/components.min.js", perl = TRUE))
    expect_false(grepl(versioned, "/logo.png", perl = TRUE))          # the app's own www/ files keep being checked
    expect_false(grepl(versioned, "/custom/app.css", perl = TRUE))
  }
})

test_that("a machine names its local tarballs once", {
  d <- withr::local_tempdir()
  for (f in c("BrassDB_0.9.2.tar.gz", "BrassDB_0.10.0.tar.gz", "BrassDB.enterprise_0.3.0.tar.gz", "bslib_0.12.0.9014.tar.gz", "notes.txt"))
    writeLines("x", file.path(d, f))
  got <- basename(brass_pack_local_packages(d))
  expect_setequal(got, c("BrassDB_0.10.0.tar.gz", "BrassDB.enterprise_0.3.0.tar.gz", "bslib_0.12.0.9014.tar.gz"))
  expect_gt(match("BrassDB.enterprise_0.3.0.tar.gz", got), match("BrassDB_0.10.0.tar.gz", got))
  withr::local_envvar(BRASSDB_LOCAL_PACKAGES = paste(file.path(d, "bslib_0.12.0.9014.tar.gz"), d, sep = ";"))
  withr::local_options(brassdb.local_packages = NULL)
  expect_length(brass_pack_local_packages(), 3)
  expect_equal(brass_pack_local_packages(""), character())
  expect_error(brass_pack_local_packages(file.path(d, "missing")), class = "brassdb_config")
})

test_that("an app on the bslib frontier build is refused without the fork's tarball", {
  app <- make_app()
  dir.create(file.path(app, "R"))
  writeLines(c("library(bslib)", "ui <- page_app_shell(title = 'x', theme = bs_theme_frontier())"), file.path(app, "R", "ui.R"))
  out <- withr::local_tempdir()
  expect_error(brass_pack(app, out, app = "demo", version = "4", download = FALSE, local_packages = character()),
               "frontier build", class = "brassdb_config")
  expect_false(dir.exists(file.path(out, "demo-4")))                 # nothing half-built is left behind
  # with a bslib tarball it builds, and the tarball is in the pack
  src <- withr::local_tempdir()
  dir.create(file.path(src, "bslib"))
  writeLines(c("Package: bslib", "Version: 0.12.0.9014", "Title: x"), file.path(src, "bslib", "DESCRIPTION"))
  tb <- file.path(src, "anyname.tar.gz")
  withr::with_dir(src, utils::tar(tb, "bslib", compression = "gzip"))
  pack <- brass_pack(app, out, app = "demo", version = "4", download = FALSE, local_packages = tb)
  expect_true(file.exists(file.path(pack, "r-packages", "local", "bslib_0.12.0.9014.tar.gz")))
  expect_false("bslib" %in% readLines(file.path(pack, "r-packages", "cran.txt")))
})

test_that("a pack with recovery to a point in time, TLS and database settings wires them into both targets", {
  app <- make_app()
  out <- withr::local_tempdir()
  cert <- file.path(out, "cert.pem"); key <- file.path(out, "key.pem")
  pack <- brass_pack(app, out, app = "demo", version = "2.0.0", processes = 2, download = FALSE,
                     tls_cert = "/etc/ssl/demo/cert.pem", tls_key = "/etc/ssl/demo/key.pem", http_port = 8443,
                     pitr = TRUE, base_backup_days = 3, base_keep = 3, pg_settings = brass_pg_settings(8, 100))
  files <- list.files(pack, recursive = TRUE, all.files = TRUE)
  txt <- unlist(lapply(file.path(pack, files[!grepl("^app/", files)]), readLines, warn = FALSE))
  expect_length(unlist(regmatches(txt, gregexpr("\\{\\{[a-z_]+\\}\\}", txt))), 0)
  cmp <- readLines(file.path(pack, "docker", "compose.yaml"))
  db <- cmp[grep("^    command: \\[\"postgres\"", cmp)]
  expect_match(db, "archive_mode=on", fixed = TRUE); expect_match(db, "wal_level=replica", fixed = TRUE)
  expect_match(db, "shared_buffers=2048MB", fixed = TRUE)
  expect_true(any(grepl("- /var/backups/demo/wal:/wal", cmp, fixed = TRUE)))
  expect_true(any(grepl("PITR: \"1\"", cmp, fixed = TRUE)))
  expect_true(any(grepl("- documents:/documents:ro", cmp, fixed = TRUE)))
  expect_true(any(grepl("\"8443:443\"", cmp, fixed = TRUE)))
  expect_true(any(grepl("/etc/ssl/demo/cert.pem:/etc/nginx/tls/cert.pem:ro", cmp, fixed = TRUE)))
  expect_equal(sum(grepl("max-size: \"10m\"", cmp, fixed = TRUE)), 5L)   # db, app1, app2, backup, nginx
  ng <- readLines(file.path(pack, "docker", "nginx.conf"))
  expect_true(any(grepl("listen 443 ssl http2;", ng, fixed = TRUE)))
  expect_true(any(grepl("ssl_certificate /etc/nginx/tls/cert.pem;", ng, fixed = TRUE)))
  expect_true(any(grepl("Strict-Transport-Security", ng, fixed = TRUE)))
  pgc <- readLines(file.path(pack, "systemd", "postgresql.conf"))
  expect_true(any(grepl("^archive_command = 'test ! -f /var/backups/demo/wal/%f.gz", pgc)))
  expect_true(any(grepl("^shared_buffers = '2048MB'$", pgc)))
  for (f in c("docker/restore.sh", "systemd/restore.sh", "docker/rotate-passwords.sh", "systemd/rotate-passwords.sh",
              "docker/pitr-setup.sh", "recovery/basebackup.sh", "recovery/pitr-restore.sh", "recovery/offsite.sh",
              "recovery/documents-backup.sh"))
    expect_true(f %in% files, info = f)
  expect_true(any(grepl("KEEP=\\$\\{KEEP:-3\\}", readLines(file.path(pack, "recovery", "basebackup.sh")))))
  expect_true(any(grepl("-mtime -3", readLines(file.path(pack, "docker", "backup.sh")), fixed = TRUE)))
  md <- readLines(file.path(pack, "PACK.md"))
  expect_true(any(grepl("Recovery to a point in time is on", md, fixed = TRUE)))
  expect_true(any(grepl("https://<server>:8443/", md, fixed = TRUE)))
  # every script parses
  # bash -n on the scripts; skipped where bash is missing or is Windows' WSL launcher without a distribution
  bash_ok <- .Platform$OS.type == "unix" && nzchar(Sys.which("bash"))
  if (bash_ok) for (f in grep("\\.sh$", files, value = TRUE))
    expect_equal(system2("bash", c("-n", shQuote(file.path(pack, f))), stdout = FALSE, stderr = FALSE), 0L, info = f)
  # settings that would break the archive are refused
  expect_error(brass_pack(app, out, app = "demo", version = "2.0.1", download = FALSE, pitr = TRUE,
                          pg_settings = c(archive_mode = "off")), class = "brassdb_config")
  expect_error(brass_pack(app, out, app = "demo", version = "2.0.2", download = FALSE,
                          pg_settings = c(work_mem = "4MB'; DROP")), class = "brassdb_config")
})

test_that("brass_pg_settings scales with memory and connections", {
  s <- brass_pg_settings(16, 100)
  expect_equal(unname(s[c("shared_buffers", "effective_cache_size", "work_mem", "maintenance_work_mem")]),
               c("4096MB", "12288MB", "40MB", "819MB"))
  expect_equal(unname(brass_pg_settings(2, 500)["work_mem"]), "4MB")
  expect_error(brass_pg_settings(0), class = "brassdb_config")
})

test_that("a CRAN package that needs a local fork installs before the local package that needs it", {
  # shiny needs bslib, the pack carries BRASS's bslib fork, and BrassDB.enterprise
  # needs shiny: shiny must install between the fork and BrassDB.enterprise.
  skip_on_cran()
  root <- withr::local_tempdir()
  make_pkg <- function(name, imports = NULL, dest) {
    d <- file.path(root, "build", name); dir.create(file.path(d, "R"), recursive = TRUE)
    writeLines(c(paste0("Package: ", name), "Version: 0.1.0", "Title: Test", "Description: Test package.",
                 "License: MIT", "Authors@R: person('A', 'B', role = c('aut', 'cre'), email = 'a@b.c')",
                 if (length(imports)) paste0("Imports: ", imports)), file.path(d, "DESCRIPTION"))
    writeLines(if (length(imports)) paste0("import(", imports, ")") else "", file.path(d, "NAMESPACE"))
    writeLines(sprintf("%s_hello <- function() '%s'", name, name), file.path(d, "R", "f.R"))
    dir.create(dest, recursive = TRUE, showWarnings = FALSE)
    withr::with_dir(dest, system2(file.path(R.home("bin"), "R"), c("CMD", "build", "--no-manual", shQuote(d)),
                                  stdout = FALSE, stderr = FALSE))
  }
  pk <- file.path(root, "r-packages")
  make_pkg("brassforkbase", dest = file.path(pk, "local"))
  make_pkg("brasscranmid", imports = "brassforkbase", dest = file.path(pk, "src", "contrib"))
  make_pkg("brasslocaltop", imports = "brasscranmid", dest = file.path(pk, "local"))
  writeLines(c("brassforkbase_0.1.0.tar.gz", "brasslocaltop_0.1.0.tar.gz"), file.path(pk, "local", "ORDER"))
  file.copy(system.file("pack", "install.R", package = "BrassDB"), file.path(pk, "install.R"))
  lib <- file.path(root, "lib")
  out <- system2(file.path(R.home("bin"), "Rscript"), c(shQuote(file.path(pk, "install.R")), shQuote(pk), shQuote(lib)),
                 stdout = TRUE, stderr = TRUE)
  expect_true(all(c("brassforkbase", "brasscranmid", "brasslocaltop") %in% rownames(installed.packages(lib.loc = lib))),
              info = paste(out, collapse = "\n"))
  expect_true(any(grepl("needed a local package: brasscranmid", out)))
})
