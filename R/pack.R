#' Build one install pack for a Shiny platform and its data stack
#'
#' Produces a folder that installs the whole platform on a clean customer
#' server with one command and no internet: the app, every R package it needs
#' (as source, installed from a local repository), BrassDB, PostgreSQL with
#' least-privilege logins, `processes` R processes behind nginx with sticky
#' sessions, an optional job worker, daily backups, and a [brass_doctor()]
#' check at the end. Upgrades back up first, migrate, and restart the app
#' processes one at a time; a rollback script returns to the previous release.
#'
#' Two targets come from the same pack:
#' * `docker/`: Docker Compose. `docker/build-images.sh` (on the build
#'   machine, once, with internet) builds and saves the images to
#'   `images.tar`; `docker/install.sh` loads and starts them on the server.
#' * `systemd/`: native Ubuntu services (`<app>@<port>.service`, a target,
#'   nginx, a backup timer). Needs R, PostgreSQL and nginx from Ubuntu's own
#'   packages; R packages come from the pack.
#'
#' Connection budgets come from [brass_pool_budget()]: `BRASSDB_POOL_MAX` is
#' set for every process so `processes` x pools fit `max_connections`.
#'
#' Secrets are never in the pack: install scripts generate the passwords on
#' the server. Files that look like data or secrets (`*.db`, `*.sqlite`,
#' `.Renviron`, `.env`, `*secret*`, `data/`, `.git/`, `renv/library/`,
#' `rsconnect/`, and the test sign-in and results of the checks, `checks/.login`
#' and `checks/out/`) are left out of the copy of the app.
#'
#' @param app_dir Folder of the Shiny app (holding `app.R`, or `ui.R` and `server.R`).
#' @param out_dir Folder the pack is written in, as `<app>-<version>/`.
#' @param app Short lower-case name, used for logins, the database, units and folders.
#' @param version Release label, for example `"2027.01.1"`.
#' @param processes Number of R processes serving the app.
#' @param max_connections PostgreSQL `max_connections` on the server.
#' @param packages CRAN packages the app needs. `NULL`: found by scanning the
#'   app's R files for `library()`, `require()` and `pkg::`.
#' @param local_packages Paths of source tarballs to ship as they are (BrassDB
#'   itself, forks such as BRASS's bslib frontier build). They win over CRAN
#'   versions. The default, [brass_pack_local_packages()], reads the option
#'   `brassdb.local_packages` or `BRASSDB_LOCAL_PACKAGES`, so a build machine
#'   names its tarballs once. An app that uses the frontier build of bslib is
#'   refused without that tarball: CRAN's bslib would install and the app
#'   would not start.
#' @param max_per_process Most connections one app process may hold, passed
#'   to [brass_pool_budget()].
#' @param download `TRUE` to download the CRAN packages and their
#'   dependencies into the pack now (needs internet on the build machine).
#'   `FALSE` writes the list only (`r-packages/cran.txt`), for a later download.
#' @param worker Path, relative to the app folder, of a job worker script
#'   (see [brass_job_worker()]), or `NULL` for none.
#' @param http_port Port nginx listens on.
#' @param tls_cert,tls_key Certificate and key paths on the server; when both
#'   are given nginx listens with TLS on `http_port`.
#' @param memory_max Memory limit per app process (systemd `MemoryMax`).
#' @param document_root Folder of the document store on the server (native target).
#' @param backup_keep_days Days of daily backups kept.
#' @param extra_env Named character vector of extra environment settings for
#'   the app (no secrets: those go in the server's env file after install).
#' @param r_version,pg_version,nginx_version Image versions for the Docker target.
#' @param repos CRAN mirror for `download = TRUE`.
#' @return The pack folder, invisibly.
#' @export
brass_pack <- function(app_dir, out_dir, app, version, processes = 4L, max_connections = 100L,
                       packages = NULL, local_packages = brass_pack_local_packages(), download = TRUE, worker = NULL,
                       http_port = 80L, tls_cert = NULL, tls_key = NULL, memory_max = "2G",
                       document_root = NULL, backup_keep_days = 14L, extra_env = character(),
                       r_version = paste(R.version$major, R.version$minor, sep = "."),
                       pg_version = "16", nginx_version = "1.27",
                       repos = getOption("repos"), max_per_process = 12L) {
  if (!grepl("^[a-z][a-z0-9_]{1,30}$", app)) brass_abort("`app` must be a short lower-case name (letters, digits, _).", class = "brassdb_config")
  if (!grepl("^[A-Za-z0-9._-]+$", version)) brass_abort("`version` may hold letters, digits, '.', '_' and '-' only.", class = "brassdb_config")
  if (!dir.exists(app_dir)) brass_abort(paste("App folder not found:", app_dir), class = "brassdb_config")
  if (!file.exists(file.path(app_dir, "app.R")) && !all(file.exists(file.path(app_dir, c("ui.R", "server.R")))))
    brass_abort("The app folder needs app.R, or ui.R and server.R.", class = "brassdb_config")
  if (!is.null(worker) && !file.exists(file.path(app_dir, worker))) brass_abort(paste("Worker script not found in the app:", worker), class = "brassdb_config")
  missing_tar <- local_packages[!file.exists(local_packages)]
  if (length(missing_tar)) brass_abort(paste("Not found:", paste(missing_tar, collapse = ", ")), class = "brassdb_config")
  processes <- as.integer(processes)
  budget <- brass_pool_budget(processes, max_connections = max_connections,
                              job_workers = if (is.null(worker)) 0L else 1L, max_per_process = max_per_process)
  pool_max <- budget$per_process[["interactive"]]
  document_root <- document_root %||% paste0("/srv/", app, "/documents")

  pack <- file.path(out_dir, paste0(app, "-", version))
  if (dir.exists(pack)) brass_abort(paste("Pack folder exists already:", pack), class = "brassdb_config")
  dir.create(pack, recursive = TRUE)
  tpl <- system.file("pack", package = "BrassDB")
  for (d in c("docker", "systemd", "scripts")) file.copy(file.path(tpl, d), pack, recursive = TRUE)

  # the app, without data or secrets
  copied <- pack_copy_app(app_dir, file.path(pack, "app"))

  # R packages: a local source repository the install scripts read offline
  contrib <- file.path(pack, "r-packages", "src", "contrib")
  dir.create(contrib, recursive = TRUE)
  # Your own packages (BrassDB, in-house ones) go in r-packages/local, apart
  # from the CRAN ones, so a new release of them rebuilds a small image layer
  # and never recompiles duckdb or RPostgres. Installed in the order given.
  local_dir <- file.path(pack, "r-packages", "local")
  dir.create(local_dir)
  local_names <- local_files <- character()
  for (tb in local_packages) {
    d <- pack_tarball_desc(tb)
    f <- sprintf("%s_%s.tar.gz", d[["Package"]], d[["Version"]])
    file.copy(tb, file.path(local_dir, f))
    local_names <- c(local_names, d[["Package"]]); local_files <- c(local_files, f)
  }
  pack_write_lines(local_files, file.path(local_dir, "ORDER"))
  needed <- unique(c(packages %||% pack_detect_packages(app_dir), "shiny", "BrassDB",
                     # a theme read from a brand file needs this package at run time; bslib only suggests it
                     if (length(list.files(app_dir, "^_brand\\.ya?ml$", recursive = TRUE))) "brand.yml"))
  pack_check_frontier(app_dir, needed, local_names, pack)
  cran <- setdiff(needed, c(local_names, pack_base_packages()))
  if (length(local_packages)) {
    # dependencies of the local tarballs come from CRAN too
    for (tb in local_packages) cran <- union(cran, setdiff(pack_tarball_deps(tb), c(local_names, pack_base_packages())))
  }
  pack_write_lines(sort(cran), file.path(pack, "r-packages", "cran.txt"))
  if (isTRUE(download) && length(cran)) {
    db <- utils::available.packages(repos = repos, type = "source")
    deps <- tools::package_dependencies(cran, db = db, which = c("Depends", "Imports", "LinkingTo"), recursive = TRUE)
    all <- setdiff(unique(c(cran, unlist(deps))), c(local_names, pack_base_packages()))
    unknown <- setdiff(all, rownames(db))
    if (length(unknown)) brass_abort(paste("Not on CRAN:", paste(unknown, collapse = ", "),
                                           "- give them in `local_packages`."), class = "brassdb_config")
    pack_warn_newer_than_cran(all, db)
    utils::download.packages(all, destdir = contrib, repos = repos, type = "source", quiet = TRUE)
  }
  file.copy(file.path(tpl, "install.R"), file.path(pack, "r-packages", "install.R"))

  ports <- 3838L + seq_len(processes) - 1L
  units <- paste0(app, "@", ports, ".service")
  services <- paste0("app", seq_len(processes))
  tls <- !is.null(tls_cert) && !is.null(tls_key)
  vars <- list(
    app = app, version = version, processes = processes, pool_max = pool_max,
    job_worker_pool = 2L, http_port = http_port, memory_max = memory_max,
    document_root = document_root, backup_keep_days = backup_keep_days,
    r_version = r_version, pg_version = pg_version, nginx_version = nginx_version,
    max_upload_mb = 50L, ports = paste(ports, collapse = " "), unit_list = paste(units, collapse = " "),
    app_services = paste(services, collapse = " "),
    worker_script = if (is.null(worker)) "" else file.path("app", worker),
    worker_install = if (is.null(worker)) "" else
      sprintf("cp systemd/worker.service /etc/systemd/system/%s-worker.service", app),
    # the worker runs the release's code too: move it to this pack's image
    worker_up = if (is.null(worker)) "" else "$C up -d --no-deps worker",
    worker_start = if (is.null(worker)) "" else sprintf("systemctl enable %s-worker.service\nsystemctl restart %s-worker.service", app, app),
    worker_restart = if (is.null(worker)) "" else sprintf("systemctl restart %s-worker.service", app),
    extra_env = paste(sprintf("%s=%s", names(extra_env), extra_env), collapse = "\n")
  )
  nginx_vars <- function(servers, listen, tls_block, cookie_flags) utils::modifyList(vars, list(
    upstream_servers = paste0("  server ", servers, ";", collapse = "\n"), listen = listen, tls_block = tls_block,
    cookie_flags = cookie_flags, security_headers = security_headers(nzchar(tls_block))))
  tls_block <- if (tls) sprintf(paste0("  ssl_certificate %s;\n  ssl_certificate_key %s;\n  ssl_protocols TLSv1.2 TLSv1.3;\n",
                                       "  ssl_session_cache shared:%s_tls:10m;\n  ssl_session_timeout 1h;"), tls_cert, tls_key, app) else ""
  # (Shiny sends nosniff on some responses: hide its copy so the header is there once)
  security_headers <- function(tls) paste0("    proxy_hide_header X-Content-Type-Options;\n",
                                           "    add_header X-Content-Type-Options \"nosniff\" always;",
                                           if (tls) "\n    add_header Strict-Transport-Security \"max-age=31536000\" always;" else "")
  # "listen ... ssl http2" is the form Ubuntu 24.04's nginx 1.24 understands
  listen <- if (tls) paste(http_port, "ssl http2") else as.character(http_port)
  # over TLS the routing cookie is sent on encrypted connections only
  cookie_flags <- if (tls) "HttpOnly; Secure; SameSite=Lax" else "HttpOnly; SameSite=Lax"

  files <- list.files(pack, recursive = TRUE, full.names = TRUE)
  # compare paths as text with forward slashes: a Windows path is not a valid regular expression
  files_norm <- normalizePath(files, winslash = "/")
  app_root <- paste0(normalizePath(file.path(pack, "app"), winslash = "/"), "/")
  files <- files[!(startsWith(files_norm, app_root) | grepl("/r-packages/(src|local)/", files_norm))]
  for (f in files) {
    v <- if (grepl("nginx\\.conf$", f)) {
      # the Docker nginx listens in plain HTTP inside the compose network (put TLS in front of it)
      if (grepl("/docker/", f)) nginx_vars(paste0(services, ":3838"), "80", "", "HttpOnly; SameSite=Lax")
      else nginx_vars(paste0("127.0.0.1:", ports), listen, tls_block, cookie_flags)
    } else vars
    pack_render(f, v)
  }
  if (is.null(worker)) unlink(file.path(pack, "systemd", "worker.service"))
  pack_write_lines(pack_compose(vars, services, worker, max_connections, http_port, extra_env), file.path(pack, "docker", "compose.yaml"))
  dcf <- base::file(file.path(pack, "pack.dcf"), open = "wb")   # LF on every platform
  write.dcf(data.frame(App = app, Version = version, Processes = processes, PoolMaxPerProcess = pool_max,
                       MaxConnections = max_connections, Budget = budget$summary,
                       BrassDB = as.character(utils::packageVersion("BrassDB")),
                       Built = format(Sys.time(), "%Y-%m-%d %H:%M UTC", tz = "UTC"),
                       AppFiles = length(copied), RPackages = length(list.files(contrib, "\\.tar\\.gz$"))),
            dcf)
  close(dcf)
  pack_write_lines(pack_readme(vars, budget, ports, worker, tls), file.path(pack, "PACK.md"))
  sh <- list.files(pack, "\\.sh$", recursive = TRUE, full.names = TRUE)
  Sys.chmod(sh, "0755")
  invisible(pack)
}

#' Source tarballs a build machine always ships in its packs
#'
#' The packages that are not on CRAN (BrassDB, BRASS's bslib frontier build,
#' BrassDB.enterprise) travel in a pack as source tarballs. Name them once
#' per machine instead of in every call: set the option
#' `brassdb.local_packages`, or the environment variable
#' `BRASSDB_LOCAL_PACKAGES`, to tarball files or folders holding them,
#' separated by `;`. When a folder (or the list) holds several versions of one
#' package, the highest version is used.
#'
#' @param paths Tarball files or folders. The default reads the option, then
#'   the environment variable.
#' @return The tarball paths, one per package, in a safe install order
#'   (BrassDB before BrassDB.enterprise).
#' @export
#' @examples
#' brass_pack_local_packages(character())
brass_pack_local_packages <- function(paths = getOption("brassdb.local_packages", Sys.getenv("BRASSDB_LOCAL_PACKAGES"))) {
  paths <- trimws(unlist(strsplit(as.character(paths), ";", fixed = TRUE)))
  paths <- paths[nzchar(paths)]
  if (!length(paths)) return(character())
  gone <- paths[!file.exists(paths)]
  if (length(gone)) brass_abort(paste("Not found (brassdb.local_packages / BRASSDB_LOCAL_PACKAGES):", paste(gone, collapse = ", ")), class = "brassdb_config")
  files <- unlist(lapply(paths, function(p) if (dir.exists(p)) list.files(p, "^[A-Za-z][A-Za-z0-9.]*_[0-9][0-9.-]*\\.tar\\.gz$", full.names = TRUE) else p))
  if (!length(files)) return(character())
  pkg <- sub("_.*$", "", basename(files))
  ver <- sub("\\.tar\\.gz$", "", sub("^[^_]*_", "", basename(files)))
  keep <- vapply(split(seq_along(files), pkg), function(i) {
    v <- numeric_version(ver[i], strict = FALSE)
    if (anyNA(v)) i[length(i)] else i[order(v, decreasing = TRUE)[1]]
  }, integer(1))
  out <- normalizePath(files[keep], winslash = "/")
  names(out) <- NULL
  # packages that depend on another local one install after it
  out[order(sub("_.*$", "", basename(out)) == "BrassDB.enterprise")]
}

# An app that uses the frontier build of bslib cannot run on CRAN's bslib.
# Refuse to build its pack without the fork's tarball, and say where it goes.
pack_check_frontier <- function(app_dir, needed, local_names, pack) {
  if (!"bslib" %in% needed || "bslib" %in% local_names) return(invisible())
  files <- list.files(app_dir, pattern = "\\.[Rr]$", recursive = TRUE, full.names = TRUE)
  files <- files[!grepl("(^|/)(renv|\\.git|tests|checks)/", files)]
  txt <- sub("#.*$", "", unlist(lapply(files, function(f) tryCatch(readLines(f, warn = FALSE), error = function(e) character()))))
  if (!any(grepl("\\b(bs_theme_frontier|page_app_shell|app_shell|frontier_icon|use_frontier_platform)\\s*\\(", txt))) return(invisible())
  unlink(pack, recursive = TRUE)
  brass_abort(paste0("This app uses BRASS's bslib frontier build, which is not on CRAN, and no bslib tarball was given: ",
                     "the server would install CRAN's bslib and the app would not start. ",
                     "Add the tarball (bslib_<version>.tar.gz) to `local_packages`, or name it once for this machine ",
                     "in BRASSDB_LOCAL_PACKAGES (see ?brass_pack_local_packages)."), class = "brassdb_config")
}

# A package installed here in a newer version than CRAN's is probably a fork
# or a development build: the pack would ship CRAN's. Say so.
pack_warn_newer_than_cran <- function(pkgs, db) {
  newer <- character()
  for (p in intersect(pkgs, rownames(db))) {
    here <- tryCatch(utils::packageVersion(p), error = function(e) NULL)
    if (!is.null(here) && here > numeric_version(db[p, "Version"]))
      newer <- c(newer, sprintf("%s (here %s, CRAN %s)", p, here, db[p, "Version"]))
  }
  if (length(newer)) warning("Installed in a newer version than CRAN's; the pack ships CRAN's unless a tarball is in `local_packages`: ",
                             paste(newer, collapse = ", "), call. = FALSE)
  invisible(newer)
}

pack_render <- function(file, vars) {
  txt <- sub("\\r$", "", readLines(file, warn = FALSE))
  for (k in names(vars)) txt <- gsub(paste0("{{", k, "}}"), as.character(vars[[k]]), txt, fixed = TRUE)
  pack_write_lines(txt, file)
}

# Pack files run on Linux: always write LF line endings, also when the pack is
# built on Windows, where writeLines() to a path writes CRLF and bash then
# refuses the scripts.
pack_write_lines <- function(txt, file) {
  con <- base::file(file, open = "wb")
  on.exit(close(con))
  writeLines(txt, con, sep = "\n", useBytes = TRUE)
}

pack_copy_app <- function(from, to) {
  files <- list.files(from, recursive = TRUE, all.files = TRUE, no.. = TRUE)
  drop <- grepl("(^|/)\\.git(/|$)|(^|/)data/|(^|/)renv/library/|(^|/)rsconnect/|(^|/)\\.Rproj\\.user/|(^|/)checks/(out/|\\.login$)", files) |
    grepl("\\.(db|sqlite|sqlite3|db-wal|db-shm|dump)$|(^|/)\\.Renviron$|(^|/)\\.env$|secret|(^|/)\\.Rhistory$", files, ignore.case = TRUE)
  keep <- files[!drop]
  for (f in keep) {
    dir.create(file.path(to, dirname(f)), recursive = TRUE, showWarnings = FALSE)
    file.copy(file.path(from, f), file.path(to, f))
  }
  # data/ exists in many apps; keep the folder, not its contents
  if (dir.exists(file.path(from, "data"))) dir.create(file.path(to, "data"), showWarnings = FALSE)
  keep
}

pack_detect_packages <- function(dir) {
  files <- list.files(dir, pattern = "\\.[Rr]$", recursive = TRUE, full.names = TRUE)
  files <- files[!grepl("(^|/)(renv|\\.git|tests)/", files)]
  txt <- unlist(lapply(files, function(f) tryCatch(readLines(f, warn = FALSE), error = function(e) character())))
  txt <- sub("#.*$", "", txt)
  a <- regmatches(txt, gregexpr("(library|require|requireNamespace)\\(\\s*['\"]?([A-Za-z][A-Za-z0-9.]*)", txt, perl = TRUE))
  a <- sub(".*\\(\\s*['\"]?", "", unlist(a))
  b <- regmatches(txt, gregexpr("\\b([A-Za-z][A-Za-z0-9.]*)::", txt, perl = TRUE))
  b <- sub("::$", "", unlist(b))
  # BrassDB features whose engine is a suggested package
  extra <- if (any(grepl("brass_analytics", txt, fixed = TRUE))) "duckdb" else character()
  # the assistant: querychat (with ellmer, shinychat) and, for inline charts, ggsql
  if (any(grepl("brass_chat", txt, fixed = TRUE))) {
    extra <- c(extra, "querychat", "yaml", "S7")
    if (any(grepl("visualize", txt, fixed = TRUE))) extra <- c(extra, "ggsql")
  }
  sort(unique(setdiff(c(a, b, extra), c(pack_base_packages(), ""))))
}

pack_base_packages <- function() {
  ip <- utils::installed.packages(priority = c("base", "recommended"))
  unique(c(rownames(ip), "R"))
}

pack_tarball_desc <- function(tarball) {
  tmp <- tempfile(); dir.create(tmp); on.exit(unlink(tmp, recursive = TRUE))
  files <- utils::untar(tarball, list = TRUE)
  desc <- files[grepl("^[^/]+/DESCRIPTION$", files)][1]
  if (is.na(desc)) brass_abort(paste("Not an R source package:", tarball), class = "brassdb_config")
  utils::untar(tarball, files = desc, exdir = tmp)
  read.dcf(file.path(tmp, desc), fields = c("Package", "Version", "Depends", "Imports", "LinkingTo"))[1, ]
}

pack_tarball_deps <- function(tarball) {
  d <- pack_tarball_desc(tarball)[c("Depends", "Imports", "LinkingTo")]
  x <- unlist(strsplit(paste(stats::na.omit(as.vector(d)), collapse = ","), ","))
  x <- trimws(sub("\\(.*$", "", x))
  setdiff(x[nzchar(x)], "R")
}

pack_compose <- function(v, services, worker, max_connections, http_port, extra_env = character()) {
  app <- v$app
  env_app <- c(
    "      BRASSDB_ENGINE: postgres", "      BRASSDB_PG_HOST: db", sprintf("      BRASSDB_PG_DB: %s", app),
    sprintf("      BRASSDB_PG_USER: %s_app", app), "      BRASSDB_PG_PASSWORD: ${BRASS_APP_PASSWORD}",
    sprintf("      BRASSDB_PG_BACKUP_USER: %s_backup", app), "      BRASSDB_PG_BACKUP_PASSWORD: ${BRASS_BACKUP_PASSWORD}",
    sprintf("      BRASSDB_POOL_MAX: \"%s\"", v$pool_max), "      BRASSDB_DOCUMENT_ROOT: /documents",
    "      BRASSDB_ANALYTICS_DIR: /analytics",
    sprintf("      BRASS_APP_PROCESSES: \"%s\"", v$processes),
    if (length(extra_env)) sprintf("      %s: \"%s\"", names(extra_env), extra_env))
  image <- sprintf("brass/%s:%s", app, v$version)
  app_service <- function(s) c(
    sprintf("  %s:", s), sprintf("    image: %s", image), "    restart: unless-stopped",
    "    environment:", env_app, "    volumes:", "      - documents:/documents", "      - analytics:/analytics",
    "    depends_on:", "      db:", "        condition: service_healthy")
  c(sprintf("# %s %s: PostgreSQL, %d app processes, nginx, backups. Made by BrassDB::brass_pack().", app, v$version, length(services)),
    sprintf("name: %s", app), "services:",
    "  db:", sprintf("    image: postgres:%s", v$pg_version), "    restart: unless-stopped",
    "    environment:", "      POSTGRES_PASSWORD: ${POSTGRES_PASSWORD}", "      BRASS_OWNER_PASSWORD: ${BRASS_OWNER_PASSWORD}",
    "      BRASS_APP_PASSWORD: ${BRASS_APP_PASSWORD}", "      BRASS_BACKUP_PASSWORD: ${BRASS_BACKUP_PASSWORD}",
    # no WAL archiving: without base backups and pruning the archive only fills
    # the disk (16 MB a minute). Recovery is to the newest nightly backup.
    sprintf("    command: [\"postgres\", \"-c\", \"max_connections=%d\"]", as.integer(max_connections)),
    "    volumes:", "      - pgdata:/var/lib/postgresql/data", sprintf("      - /opt/brass/%s/initdb:/docker-entrypoint-initdb.d:ro", app),
    "    healthcheck:", "      test: [\"CMD-SHELL\", \"pg_isready -U postgres\"]", "      interval: 5s", "      timeout: 5s", "      retries: 20",
    unlist(lapply(services, app_service)),
    if (!is.null(worker)) c("  worker:", sprintf("    image: %s", image), "    restart: unless-stopped",
                            sprintf("    command: [\"Rscript\", \"app/%s\"]", worker),
                            "    healthcheck:", "      disable: true",   # the image's check asks the app's port, which a worker does not serve
                            "    environment:", sub("BRASSDB_POOL_MAX: .*", "BRASSDB_POOL_MAX: \"2\"", env_app),
                            "    volumes:", "      - documents:/documents", "      - analytics:/analytics",
                            "    depends_on:", "      db:", "        condition: service_healthy"),
    "  migrate:", sprintf("    image: %s", image), "    profiles: [\"tools\"]",
    "    command: [\"Rscript\", \"scripts/migrate.R\", \"app/migrations\"]",
    "    environment:", sub("BRASSDB_PG_USER: .*", sprintf("BRASSDB_PG_USER: %s_owner", app),
                            sub("BRASSDB_PG_PASSWORD: .*", "BRASSDB_PG_PASSWORD: ${BRASS_OWNER_PASSWORD}", env_app)),
    "    depends_on:", "      db:", "        condition: service_healthy",
    "  doctor:", sprintf("    image: %s", image), "    profiles: [\"tools\"]",
    "    command: [\"Rscript\", \"scripts/doctor.R\"]",
    "    environment:", env_app, "      BRASS_BACKUP_DIR: /backups",
    "    volumes:", "      - documents:/documents", "      - analytics:/analytics", sprintf("      - /var/backups/%s:/backups:ro", app),
    "  backup:", sprintf("    image: postgres:%s", v$pg_version), "    restart: unless-stopped",
    "    command: [\"/bin/sh\", \"/scripts/backup.sh\"]",
    "    environment:", "      BRASS_BACKUP_PASSWORD: ${BRASS_BACKUP_PASSWORD}",
    "    volumes:", sprintf("      - /opt/brass/%s/backup.sh:/scripts/backup.sh:ro", app), sprintf("      - /opt/brass/%s/backup-once.sh:/scripts/backup-once.sh:ro", app), sprintf("      - /var/backups/%s:/backups", app),
    "    depends_on:", "      db:", "        condition: service_healthy",
    "  nginx:", sprintf("    image: nginx:%s", v$nginx_version), "    restart: unless-stopped",
    "    ports:", sprintf("      - \"%d:80\"", as.integer(http_port)),
    "    volumes:", sprintf("      - /opt/brass/%s/nginx.conf:/etc/nginx/conf.d/default.conf:ro", app),
    "    depends_on:", paste0("      - ", services),
    "volumes:", "  pgdata:", "  documents:", "  analytics:")
}

pack_readme <- function(v, budget, ports, worker, tls) {
  c(sprintf("# %s %s install pack", v$app, v$version), "",
    sprintf("Built with BrassDB %s. %d app processes behind nginx (sticky sessions), PostgreSQL %s, daily backups%s.",
            utils::packageVersion("BrassDB"), v$processes, v$pg_version, if (!is.null(worker)) ", a job worker" else ""),
    "", "Connection budget: ", budget$summary, "",
    "## Install with Docker (recommended for repeatable customer servers)", "",
    "1. On the build machine, once, with internet: `./docker/build-images.sh`. It writes `images.tar`.",
    "2. Copy this whole folder to the server (USB disk is fine).",
    "3. On the server: `sudo ./docker/install.sh`. It loads the images, generates passwords in `docker/.env`, creates the logins, runs migrations, starts everything and runs the doctor.",
    sprintf("4. Open http://<server>:%s/.", v$http_port), "",
    "A pack built or copied on Windows has no executable bit on its scripts: on the server run `chmod +x docker/*.sh systemd/*.sh` once before the steps here.", "",
    "Upgrade: copy the new pack beside the old one and run `sudo ./docker/upgrade.sh <old pack folder>` from the new one: backup, migrations, then one app process at a time; the database and nginx keep running.",
    "Rollback: from the old pack, `sudo ./docker/rollback.sh <new pack folder>`.", "",
    "Packs built with BrassDB 0.11.2 or earlier archived the database log to a `wal` volume that is never emptied. After upgrading, free that space with `docker volume ls` and `docker volume rm <project>_wal`.", "",
    "## Backups and recovery", "",
    sprintf("A full database backup is taken every night and kept %s days. Recovery is to the newest backup: work entered since then is lost. Copy the backups off the server regularly; the document store and the analytics folder are not yet in them.",
            v$backup_keep_days), "",
    "## Install natively on Ubuntu 24.04", "",
    "1. `sudo apt-get install -y r-base r-base-dev postgresql nginx curl libpq-dev libssl-dev libcurl4-openssl-dev libuv1-dev` (from the Ubuntu archive or a local mirror).",
    "2. From this folder: `sudo ./systemd/install.sh`. R packages install from `r-packages/` with no internet.",
    sprintf("3. App processes: `systemctl status %s.target`; ports %s on 127.0.0.1; nginx on port %s%s.",
            v$app, paste(ports, collapse = ", "), v$http_port, if (tls) " with TLS" else ""),
    "", "Upgrade: `sudo ./systemd/upgrade.sh` from the new pack. Code rollback: `sudo ./systemd/rollback.sh`.",
    "To undo migrations too, restore the pre-upgrade backup in `/var/backups/<app>/` with `BrassDB::brass_restore()` or `pg_restore`.", "",
    "## Check", "", "`Rscript scripts/doctor.R` (native, from `/srv/<app>/current` with the env file loaded) or `docker compose -f docker/compose.yaml --env-file docker/.env run --rm doctor`.", "",
    "## Secrets", "", "Passwords are generated on the server at install time and live only in `docker/.env` or `/etc/<app>/<app>.env`. Never copy those files into a pack or into git.")
}
