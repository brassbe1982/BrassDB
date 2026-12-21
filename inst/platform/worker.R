# Background worker for {{title}}: jobs (exports), outbox events, the audit
# sealer, analytics refresh, the nightly document check and, with
# BrassDB.enterprise, the operations runner (history, alerts, slow
# statements) that feeds the cockpit. One process, run
# by the pack as {{name}}-worker (systemd) or the "worker" service (Docker).
suppressPackageStartupMessages(library(BrassDB))
# run from the app folder, however the service started us (Rscript app/worker.R)
me <- sub("^--file=", "", grep("^--file=", commandArgs(FALSE), value = TRUE))
if (length(me)) setwd(dirname(normalizePath(me[1])))
for (f in c("R/db.R", "R/access.R", "R/svc_notes.R")) source(f)
dev <- !nzchar(Sys.getenv("BRASSDB_ENGINE"))
cfg <- if (dev) brass_config("sqlite", path = "data/{{name}}.db") else brass_config(application_name = "{{name}}/worker")
brass_pool(cfg)
if (dev && !nzchar(Sys.getenv("BRASSDB_DOCUMENT_ROOT"))) options(brassdb.document_root = file.path(getwd(), "data", "documents"))
if (requireNamespace("duckdb", quietly = TRUE))
  brass_analytics_setup(Sys.getenv("BRASSDB_ANALYTICS_DIR", "data/extracts"),
                        tables = list(notes = list(key = "id", updated = "updated_at")), threads = 2)
anchor <- Sys.getenv("BRASSDB_AUDIT_ANCHOR_FILE", if (dev) "data/audit-anchors.csv" else "")

jobs <- list(brass_export = brass_export_handler())
events <- list(
  "note.added" = function(payload, event) TRUE,   # e.g. notify someone; must be safe to run twice
  "extracts.refresh" = brass_analytics_handler()
)
every <- function(seconds) { last <- -Inf; function() { now <- as.numeric(Sys.time()); if (now - last >= seconds) { last <<- now; TRUE } else FALSE } }
seal_due <- every(60); refresh_due <- every(300); reconcile_due <- every(24 * 3600)
# alerts go to the channels set in the env file; with none, to a file the cockpit's admin can read
ops_channels <- function() {
  ch <- list()
  hook <- Sys.getenv("PLATFORM_ALERT_WEBHOOK")
  if (nzchar(hook)) ch$webhook <- BrassDB.enterprise::brass_alert_to_webhook(hook)
  smtp <- Sys.getenv("PLATFORM_ALERT_SMTP"); to <- Sys.getenv("PLATFORM_ALERT_EMAIL"); login <- Sys.getenv("BRASS_ALERT_SMTP_USER")
  if (nzchar(smtp) && nzchar(to))
    ch$email <- BrassDB.enterprise::brass_alert_to_email(strsplit(to, "[,; ]+")[[1]], Sys.getenv("PLATFORM_ALERT_FROM", to),
                                                        smtp, username = if (nzchar(login)) login)
  if (!length(ch)) ch$file <- BrassDB.enterprise::brass_alert_to_file(Sys.getenv("PLATFORM_ALERT_FILE", if (dev) "data/alerts.log" else file.path(Sys.getenv("BRASS_BACKUP_DIR", "."), "alerts.log")))
  ch
}
ops_tick <- if (platform_enterprise) BrassDB.enterprise::brass_ops_runner(channels = ops_channels(), app = if (!is.null(platform_processes())) "{{name}}",
                                                                          app_processes = platform_processes())
stop_at <- as.numeric(Sys.getenv("WORKER_MAX_SECONDS", "Inf"))
t0 <- as.numeric(Sys.time())
log <- function(...) message(format(Sys.time(), "%Y-%m-%d %H:%M:%SZ ", tz = "UTC"), ...)
repeat {
  tryCatch({
    n <- brass_outbox_dispatch(events)$done
    n <- n + brass_job_worker(jobs, max_jobs = 20, idle_exit = 0, poll = 0)
    if (seal_due()) { s <- brass_audit_seal(anchor_file = if (nzchar(anchor)) anchor else NULL); if (s$sealed) log("sealed ", s$sealed, " audit rows") }
    if (refresh_due() && requireNamespace("duckdb", quietly = TRUE)) brass_analytics_refresh()
    if (reconcile_due()) print(brass_document_reconcile(fix = TRUE)$summary)
    if (!is.null(ops_tick)) { p <- attr(ops_tick(), "problems"); if (length(p)) log("operations: ", paste(names(p), p, sep = ": ", collapse = "; ")) }
    if (n == 0) Sys.sleep(1)
  }, error = function(e) { log("worker: ", conditionMessage(e)); Sys.sleep(5) })
  if (as.numeric(Sys.time()) - t0 > stop_at) break
}
brass_close()
