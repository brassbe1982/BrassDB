#' Check a BrassDB deployment end to end
#'
#' One command to run after every install, upgrade or power cut. It checks
#' that the pool connects, that the app's login is not a superuser and does
#' not own its tables (so clinic scoping applies), that timeouts are set,
#' that the pool budget fits the server, that WAL archiving is alive, that
#' the newest backup is recent, that no migration is pending, that the
#' document store matches its metadata, that no job is stuck, and that every
#' app process sent a heartbeat. Checks that do not apply, or that the login
#' may not see, are reported as `skip`.
#'
#' @param pool Pool name.
#' @param migrations Folder of migrations to compare with the database, or `NULL`.
#' @param backup_dir Folder of backups; the newest file must be younger than
#'   `backup_max_age_hours`. `NULL` skips the check. When it holds a `base`
#'   folder (packs with recovery to a point in time), the newest base backup
#'   must be younger than `base_backup_max_age_days`.
#' @param backup_max_age_hours Age limit of the newest backup.
#' @param base_backup_max_age_days Age limit of the newest base backup.
#' @param document_store Root of the document store, or `NULL` to skip.
#' @param app App name for the heartbeat check (see [brass_heartbeat()]), or `NULL`.
#' @param app_processes Expected number of app processes, to check
#'   heartbeats and `max_connections`.
#' @return A data frame of class `brass_doctor` with `check`, `status`
#'   (`ok`, `warn`, `fail`, `skip`) and `detail`. Printing it shows a report;
#'   `all(x$status != "fail")` tells a script whether to go on.
#' @export
#' @examples
#' brass_pool(brass_config("sqlite", path = tempfile(fileext = ".db")))
#' brass_doctor()
#' brass_close()
brass_doctor <- function(pool = "default", migrations = NULL, backup_dir = NULL, backup_max_age_hours = 26,
                         base_backup_max_age_days = 8,
                         document_store = NULL, app = NULL, app_processes = NULL) {
  ctx <- get_ctx(pool)
  out <- list()
  add <- function(check, status, detail) out[[length(out) + 1]] <<- data.frame(check = check, status = status, detail = detail,
                                                                                stringsAsFactors = FALSE)
  safely <- function(check, f) tryCatch(f(), error = function(e) add(check, "skip", conditionMessage(e)))
  q1 <- function(sql) brass_query(sql, pool = pool)

  h <- brass_health(pool)
  if (!h$ok) {
    add("connect", "fail", h$error)
    return(structure(do.call(rbind, out), class = c("brass_doctor", "data.frame")))
  }
  add("connect", "ok", sprintf("%s, round trip %.1f ms", ctx$engine, h$latency_ms))

  if (ctx$engine == "postgres") {
    safely("login", function() {
      r <- q1("SELECT current_user AS u, rolsuper AS su, rolbypassrls AS bypass FROM pg_roles WHERE rolname = current_user")
      # only tables under row-level security matter: their owner bypasses it.
      # Tables the app creates for itself (brass_runtime) are not scoped.
      owned <- q1("SELECT count(*) AS n FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace
                   WHERE c.relkind = 'r' AND n.nspname = current_schema() AND pg_get_userbyid(c.relowner) = current_user
                     AND c.relrowsecurity")$n
      scoped <- tryCatch(sum(brass_clinic_status(pool)$policy), error = function(e) 0)
      if (isTRUE(r$su)) add("login", if (scoped > 0) "fail" else "warn", sprintf("'%s' is a superuser: clinic scoping and least privilege do not apply", r$u))
      else if (owned > 0 && scoped > 0) add("login", "fail", sprintf("'%s' owns %d clinic-scoped tables, so row-level security does not apply to it", r$u, owned))
      else add("login", "ok", sprintf("'%s', not superuser%s", r$u, if (scoped > 0) sprintf(", %d clinic-scoped tables apply", scoped) else ""))
    })
    safely("timeouts", function() {
      st <- q1("SELECT current_setting('statement_timeout') AS s, current_setting('idle_in_transaction_session_timeout') AS i, current_setting('lock_timeout') AS l")
      zero <- c(statement = st$s, idle_in_transaction = st$i, lock = st$l) %in% c("0", "0ms")
      add("timeouts", if (any(zero)) "warn" else "ok",
          sprintf("statement %s, lock %s, idle in transaction %s", st$s, st$l, st$i))
    })
    safely("connections", function() {
      mc <- as.integer(q1("SELECT current_setting('max_connections') AS m")$m)
      used <- q1("SELECT count(*) AS n FROM pg_stat_activity")$n
      # an app process's budget: BRASSDB_POOL_MAX (set by packs) or this process's own pools
      env_max <- suppressWarnings(as.integer(Sys.getenv("BRASSDB_POOL_MAX", "")))
      mine <- if (!is.na(env_max)) env_max else sum(vapply(brass_pools(), function(p) get_ctx(p)$config$pool_max, integer(1)))
      need <- if (!is.null(app_processes)) mine * as.integer(app_processes) else mine
      st <- if (need > mc - 5) "fail" else if (used > 0.8 * mc) "warn" else "ok"
      add("connections", st, sprintf("%d in use of max_connections %d; %d per app process%s",
                                     used, mc, mine, if (!is.null(app_processes)) sprintf(", x %s processes = %d", app_processes, need) else ""))
    })
    safely("wal_archive", function() {
      mode <- q1("SELECT current_setting('archive_mode') AS m")$m
      if (mode == "off") return(add("wal_archive", "warn", "archive_mode is off: recovery is to the newest backup only, not to a chosen time"))
      up <- q1("SELECT EXTRACT(EPOCH FROM now() - pg_postmaster_start_time()) AS s")$s
      a <- q1("SELECT archived_count, failed_count, last_archived_time, last_failed_time, now() AS now FROM pg_stat_archiver")
      age <- if (is.na(a$last_archived_time)) Inf else as.numeric(difftime(a$now, a$last_archived_time, units = "mins"))
      failing <- !is.na(a$last_failed_time) && (is.na(a$last_archived_time) || a$last_failed_time > a$last_archived_time)
      fresh <- !is.finite(age) && up < 600   # a server started minutes ago may not have filled a segment yet
      add("wal_archive", if (failing) "fail" else if (fresh) "ok" else if (age > 60) "warn" else "ok",
          sprintf("%s archived, %s failed, last %s; a chosen-time restore also needs a base backup (see base_backup)", a$archived_count, a$failed_count,
                  if (is.finite(age)) sprintf("%.0f min ago", age) else "never"))
    })
  } else {
    safely("sqlite", function() {
      jm <- q1("PRAGMA journal_mode")[[1]]
      ic <- q1("PRAGMA quick_check")[[1]][1]
      add("sqlite", if (tolower(jm) == "wal" && ic == "ok") "ok" else "warn", sprintf("journal_mode %s, quick_check %s", jm, ic))
    })
  }

  if (!is.null(backup_dir)) safely("backup", function() {
    f <- list.files(backup_dir, full.names = TRUE, recursive = TRUE)
    # the log archive and the document copy change all day: judge the database backups
    f <- f[!grepl("/(wal|documents|base)/", f)]
    if (any(grepl("\\.dump$", f))) f <- f[grepl("\\.dump$", f)]
    f <- f[file.info(f)$size > 0]
    if (!length(f)) return(add("backup", "fail", paste("no backup file in", backup_dir)))
    newest <- f[which.max(file.mtime(f))]
    age <- as.numeric(difftime(Sys.time(), file.mtime(newest), units = "hours"))
    add("backup", if (age > backup_max_age_hours) "fail" else "ok", sprintf("newest %s, %.1f h old", basename(newest), age))
    base <- list.files(file.path(backup_dir, "base"), "^[0-9TZ]+$", full.names = TRUE)
    if (length(base)) {
      done <- file.path(base, "finished")
      done <- done[file.exists(done)]
      at <- if (length(done)) max(as.POSIXct(vapply(done, function(x) readLines(x, n = 1L, warn = FALSE), ""), tz = "UTC")) else NA
      age_d <- if (is.na(at)) Inf else as.numeric(difftime(Sys.time(), at, units = "days"))
      add("base_backup", if (age_d > base_backup_max_age_days) "warn" else "ok",
          if (is.finite(age_d)) sprintf("%d base backups, newest %.1f days old: recovery to any time since %s UTC",
                                        length(done), age_d, format(min(as.POSIXct(vapply(done, function(x) readLines(x, n = 1L, warn = FALSE), ""), tz = "UTC")), "%Y-%m-%d %H:%M"))
          else "no finished base backup")
    }
  })

  if (!is.null(migrations)) safely("migrations", function() {
    s <- brass_migration_status(migrations, pool = pool)
    pend <- sum(s$state %in% c("pending", "changed"))
    add("migrations", if (pend) "fail" else "ok", sprintf("%d applied, %d pending or changed", sum(s$state == "applied"), pend))
  })

  if (!is.null(document_store)) safely("documents", function() {
    has <- brass_with_connection(function(con) DBI::dbExistsTable(con, "brass_documents"), pool = pool)
    if (!has) return(add("documents", "skip", "no brass_documents table"))
    r <- brass_document_reconcile(verify = FALSE, store = document_store, pool = pool)$summary
    bad <- r$missing + r$corrupt
    add("documents", if (bad) "fail" else if (r$orphans) "warn" else "ok",
        sprintf("%d documents, %d missing, %d orphan files", r$documents, r$missing, r$orphans))
  })

  safely("jobs", function() {
    has <- brass_with_connection(function(con) DBI::dbExistsTable(con, "brass_jobs"), pool = pool)
    if (!has) return(add("jobs", "skip", "no brass_jobs table"))
    j <- q1("SELECT status, count(*) AS n FROM brass_jobs GROUP BY status")
    n <- function(s) sum(j$n[j$status == s])
    cutoff <- format(Sys.time() - 3600, "%Y-%m-%d %H:%M:%S", tz = "UTC")
    stuck <- brass_query("SELECT count(*) AS n FROM brass_jobs WHERE status = 'running' AND started_at < ?", list(cutoff), pool = pool)$n
    add("jobs", if (stuck > 0) "warn" else if (n("failed") > 0) "warn" else "ok",
        sprintf("%d queued, %d running (%d over 1 h), %d failed", n("queued"), n("running"), stuck, n("failed")))
  })

  safely("outbox", function() {
    has <- brass_with_connection(function(con) DBI::dbExistsTable(con, "brass_outbox"), pool = pool)
    if (!has) return(add("outbox", "skip", "no brass_outbox table"))
    s <- brass_outbox_status(pool = pool)
    pend <- sum(s$n[s$status == "pending"]); dead <- sum(s$n[s$status == "dead"])
    lag <- suppressWarnings(max(c(0, s$oldest_pending_s), na.rm = TRUE))
    add("outbox", if (dead > 0 || lag > 600) "warn" else "ok",
        sprintf("%d pending (oldest %d s), %d dead letters", pend, as.integer(lag), dead))
  })

  safely("audit_chain", function() {
    tbl <- get_ctx(pool)$config$audit_table
    cols <- brass_with_connection(function(con) if (DBI::dbExistsTable(con, tbl)) DBI::dbListFields(con, tbl) else character(), pool = pool)
    if (!"chain_hash" %in% cols) return(add("audit_chain", "skip", "audit log not chained (brass_audit_chain_setup())"))
    v <- brass_audit_verify(pool = pool)
    add("audit_chain", if (!v$ok) "fail" else if (v$unsealed > 1000) "warn" else "ok",
        if (v$ok) sprintf("%.0f sealed rows verified, %.0f waiting for the sealer", v$checked, v$unsealed) else v$problem)
  })

  if (!is.null(.brass$analytics)) safely("extracts", function() {
    f <- brass_analytics_freshness()
    old <- suppressWarnings(max(c(0, f$age_s), na.rm = TRUE)) / 3600
    miss <- sum(is.na(f$refreshed_at))
    add("extracts", if (miss > 0 || old > 26) "warn" else "ok",
        sprintf("%d analytics tables, oldest refreshed %.1f h ago%s", nrow(f), old, if (miss) sprintf(", %d never refreshed", miss) else ""))
    # counts only mean something through a login that sees every clinic
    if (is.na(tryCatch(brass_clinic_id(pool), error = function(e) NA_integer_))) {
      k <- brass_analytics_check(keys = FALSE, pool = pool)
      bad <- k[k$status == "differs", , drop = FALSE]
      add("extract_rows", if (nrow(bad)) "warn" else "ok",
          if (nrow(bad)) paste(sprintf("%s: %s", bad$table, bad$detail), collapse = "; ")
          else sprintf("%d extracts match their tables (%d with newer rows waiting)", nrow(k), sum(k$status == "stale")))
    }
  })

  if (length(.brass$chat_specs)) safely("assistant", function() {
    st <- brass_chat_status(pool = pool)
    add("assistant", st$status, st$detail)
  })

  if (!is.null(app)) safely("processes", function() {
    s <- brass_runtime_status(app = app, pool = pool)
    alive <- if (nrow(s)) sum(s$alive & s$role == "app") else 0
    want <- app_processes %||% max(alive, 1)
    # many more than expected: processes are starting and dying in a loop
    add("processes", if (alive < want) "fail" else if (alive > 2 * want + 1) "warn" else "ok",
        sprintf("%d app processes sent a heartbeat in the last 90 s (%d expected; a restarted process shows twice until its old entry ages out)", alive, want))
  })

  structure(do.call(rbind, out), class = c("brass_doctor", "data.frame"))
}

#' @export
print.brass_doctor <- function(x, ...) {
  mark <- c(ok = "OK  ", warn = "WARN", fail = "FAIL", skip = "SKIP")
  cat("BrassDB doctor\n")
  for (i in seq_len(nrow(x))) cat(sprintf("  [%s] %-12s %s\n", mark[[x$status[i]]], x$check[i], x$detail[i]))
  n <- table(factor(x$status, levels = names(mark)))
  cat(sprintf("  %d ok, %d warn, %d fail, %d skip\n", n[["ok"]], n[["warn"]], n[["fail"]], n[["skip"]]))
  invisible(x)
}
