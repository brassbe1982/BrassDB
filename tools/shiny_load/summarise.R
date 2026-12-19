# Rscript summarise.R <outdir> <label> <sessions> <app processes> <write_lock> <think> <seconds>  -> appends to <outdir>/summary.csv
a <- commandArgs(trailingOnly = TRUE)
f <- list.files(file.path(a[1], a[2]), "\\.csv$", full.names = TRUE)
d <- do.call(rbind, lapply(f, function(x) tryCatch(read.csv(x), error = function(e) NULL)))
dur <- as.numeric(a[7])
steady <- d[d$t >= min(d$t) + dur * 0.3, ]
ops <- c("search", "pay", "report")
q <- function(x, p) if (length(x)) round(unname(quantile(x, p, na.rm = TRUE)), 1) else NA
row <- function(op) {
  x <- if (op == "ALL") steady[steady$op %in% ops, ] else steady[steady$op == op, ]
  data.frame(label = a[2], sessions = as.integer(a[3]), app_processes = as.integer(a[4]), write_lock = a[5], think_s = as.numeric(a[6]),
             duration_s = dur, op = op, n = nrow(x), errors = sum(!x$ok), error_pct = round(100 * mean(!x$ok), 3),
             p50_ms = q(x$ms[x$ok], .5), p95_ms = q(x$ms[x$ok], .95), p99_ms = q(x$ms[x$ok], .99), max_ms = q(x$ms[x$ok], 1),
             ops_per_s = round(nrow(x) / (dur * 0.7), 1))
}
conn <- d[d$op == "connect", ]
early <- sum(d$op %in% c("ws_error", "ws_closed_early", "page") & !d$ok)
res_reconnects <- sum(d$op == "reconnect")
res <- do.call(rbind, lapply(c("ALL", ops), row))
res$sessions_connected <- nrow(conn); res$session_failures <- early; res$reconnects <- res_reconnects
res$environment <- sprintf("date=%s UTC; cores=%d; cpu=%s; r=%s; brassdb=%s; pg=16", format(Sys.time(), "%Y-%m-%d %H:%M", tz = "UTC"),
                           parallel::detectCores(), gsub(".*: ", "", grep("model name", readLines("/proc/cpuinfo"), value = TRUE)[1]),
                           getRversion(), utils::packageVersion("BrassDB"))
out <- file.path(a[1], "summary.csv")
write.table(res, out, sep = ",", row.names = FALSE, col.names = !file.exists(out), append = file.exists(out))
print(res[, c("op", "n", "error_pct", "p50_ms", "p95_ms", "p99_ms", "ops_per_s", "sessions_connected", "session_failures", "reconnects")])
