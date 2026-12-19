# Simulated browser sessions over the real Shiny protocol (HTTP page, then
# the websocket), through nginx. One R process drives `n` sessions at once.
# Rscript client.R <url> <n sessions> <seconds> <think seconds> <out.csv> <seed>
a <- commandArgs(trailingOnly = TRUE)
url <- a[1]; n <- as.integer(a[2]); dur <- as.numeric(a[3]); think <- as.numeric(a[4]); out <- a[5]; set.seed(as.integer(a[6]))
library(websocket); library(later); library(jsonlite)
ws_url <- paste0(sub("^http", "ws", sub("/$", "", url)), "/websocket/")
res <- new.env(); res$rows <- list(); res$k <- 0L
record <- function(...) { res$k <- res$k + 1L; res$rows[[res$k]] <- data.frame(..., stringsAsFactors = FALSE) }
t_end <- Sys.time() + dur
start_session <- function(i) {
  s <- new.env(); s$i <- i; s$pay <- 0; s$rep <- 0; s$pending <- NULL
  t0 <- Sys.time()
  h <- tryCatch(curl::curl_fetch_memory(url), error = function(e) NULL)
  if (is.null(h) || h$status_code != 200) { record(session = i, op = "page", ms = NA, ok = FALSE, t = as.numeric(Sys.time())); return() }
  hdr <- rawToChar(h$headers)
  cookie <- regmatches(hdr, regexpr("brass_route=[^;\r\n]+", hdr))
  record(session = i, op = "page", ms = as.numeric(Sys.time() - t0, units = "secs") * 1000, ok = TRUE, t = as.numeric(Sys.time()))
  ws <- WebSocket$new(ws_url, headers = if (length(cookie)) list(Cookie = cookie) else list(), autoConnect = FALSE)
  s$ws <- ws
  send <- function(op, data) {
    s$pending <- list(op = op, t0 = Sys.time(), out = c(search = "search", pay = "paid", report = "rep")[[op]])
    ok <- tryCatch({ ws$send(toJSON(list(method = "update", data = data), auto_unbox = TRUE)); TRUE }, error = function(e) FALSE)
    if (!ok) s$pending <- NULL
  }
  next_action <- function() {
    if (Sys.time() > t_end) { try(ws$close(), silent = TRUE); return() }
    later(function() {
      if (isTRUE(s$closed)) return()
      if (Sys.time() > t_end) { try(ws$close(), silent = TRUE); return() }
      r <- runif(1)
      if (r < 0.6) send("search", list(q = paste0(sample(LETTERS, 1), sample(letters, 1))))
      else if (r < 0.95) { s$pay <- s$pay + 1; send("pay", list(pay = s$pay)) }
      else { s$rep <- s$rep + 1; send("report", list(report = s$rep)) }
    }, think * runif(1, 0.5, 1.5))
  }
  ws$onOpen(function(e) {
    s$t_open <- Sys.time()
    init <- list(q = "", pay = 0, report = 0, .clientdata_output_search_hidden = FALSE, .clientdata_output_paid_hidden = FALSE,
                 .clientdata_output_rep_hidden = FALSE, .clientdata_url_protocol = "http:", .clientdata_url_hostname = "localhost",
                 .clientdata_url_port = "", .clientdata_url_pathname = "/", .clientdata_url_search = "", .clientdata_url_hash_initial = "",
                 .clientdata_url_hash = "", .clientdata_pixelratio = 1, .clientdata_singletons = "", .clientdata_allowDataUriScheme = TRUE)
    ws$send(toJSON(list(method = "init", data = init), auto_unbox = TRUE))
    record(session = i, op = "connect", ms = as.numeric(Sys.time() - t0, units = "secs") * 1000, ok = TRUE, t = as.numeric(Sys.time()))
    next_action()
  })
  ws$onMessage(function(e) {
    m <- tryCatch(fromJSON(e$data, simplifyVector = FALSE), error = function(err) NULL)
    if (is.null(m) || is.null(s$pending)) return()
    p <- s$pending
    got <- !is.null(m$values[[p$out]])
    err <- !is.null(m$errors[[p$out]])
    if (got || err) {
      record(session = i, op = p$op, ms = as.numeric(Sys.time() - p$t0, units = "secs") * 1000, ok = got && !err, t = as.numeric(Sys.time()))
      s$pending <- NULL
      next_action()
    }
  })
  ws$onError(function(e) record(session = i, op = "ws_error", ms = NA, ok = FALSE, t = as.numeric(Sys.time())))
  ws$onClose(function(e) {
    s$closed <- TRUE
    if (Sys.time() < t_end) {
      # the process went away (restart, upgrade): like a user, reload the page after 2 s
      record(session = i, op = "ws_closed_early", ms = NA, ok = FALSE, t = as.numeric(Sys.time()))
      if (!is.null(s$pending)) record(session = i, op = s$pending$op, ms = NA, ok = FALSE, t = as.numeric(Sys.time()))
      later(function() { record(session = i, op = "reconnect", ms = NA, ok = TRUE, t = as.numeric(Sys.time())); start_session(i) }, 2)
    }
  })
  ws$connect()
}
# ramp: open sessions spread over the first 30% of the run
ramp <- dur * 0.3
for (i in seq_len(n)) later((function(i) function() start_session(i))(i), ramp * (i - 1) / max(n, 1))
while (Sys.time() < t_end + 15) later::run_now(0.1)
rows <- if (res$k) do.call(rbind, res$rows) else data.frame()
write.csv(rows, out, row.names = FALSE)
