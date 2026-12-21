for (engine in test_engines()) {
  test_that(paste0("[", engine, "] jobs run once, retry, fail, cancel and recover"), {
    local_pool(engine)
    brass_job_setup()
    id <- brass_with_actor("compta.test", function()
      brass_job_submit("report", list(year = 2026, months = 1:3, label = "Rapport annuel")))
    flaky <- 0
    handlers <- list(
      report = function(p, job) data.frame(month = p$months, total = p$months * 1000, by = brass_actor()$username),
      flaky = function(p, job) { flaky <<- flaky + 1; if (flaky < 2) stop("temporary"); "ok" },
      broken = function(p, job) stop("always broken"))
    expect_equal(brass_job_status(id)$status, "queued")
    expect_null(brass_job_result(id))
    n <- brass_job_worker(handlers, idle_exit = 0)
    expect_equal(n, 1)
    expect_equal(brass_job_status(id)$status, "done")
    res <- brass_job_result(id)
    expect_equal(res$total, c(1000, 2000, 3000))
    expect_equal(unique(res$by), "compta.test")

    f <- brass_job_submit("flaky", max_attempts = 3)
    b <- brass_job_submit("broken", max_attempts = 2)
    brass_job_worker(handlers, idle_exit = 0, retry_after = 0)
    expect_equal(brass_job_status(f)$status, "done")
    expect_equal(brass_job_result(f), "ok")
    st <- brass_job_status(b)
    expect_equal(st$status, "failed")
    expect_equal(st$attempts, 2)
    expect_match(st$error, "always broken")

    later <- brass_job_submit("report", list(months = 1), run_after = Sys.time() + 3600)
    c1 <- brass_job_submit("report", list(months = 1))
    expect_true(brass_job_cancel(c1))
    expect_equal(brass_job_worker(handlers, idle_exit = 0), 0)
    expect_equal(brass_job_status(later)$status, "queued")
    expect_equal(brass_job_status(c1)$status, "cancelled")

    # a job whose worker died goes back to the queue
    brass_execute("UPDATE brass_jobs SET status = 'running', started_at = '2000-01-01 00:00:00', run_after = '2000-01-01 00:00:00' WHERE id = ?", list(later))
    expect_equal(brass_job_recover(stale_minutes = 5), 1)
    expect_equal(brass_job_worker(handlers, idle_exit = 0), 1)
    expect_equal(brass_job_status(later)$status, "done")
  })

  test_that(paste0("[", engine, "] a job reports progress and stops when cancelled while running"), {
    local_pool(engine)
    brass_job_setup()
    seen <- numeric()
    handlers <- list(
      steps = function(p, job) { for (i in 1:4) brass_job_progress(i / 4, sprintf("%d of 4", i)); "ok" },
      endless = function(p, job) {
        for (i in 1:100) {
          if (i == 3) expect_true(brass_job_cancel(job$id))            # someone presses Cancel
          brass_job_progress(i / 100)
          seen <<- c(seen, i)
        }
        "never"
      })
    a <- brass_job_submit("steps")
    b <- brass_job_submit("endless")
    brass_job_worker(handlers, idle_exit = 0)
    st <- brass_job_status(a)
    expect_equal(st$status, "done"); expect_equal(st$progress, 1); expect_equal(st$progress_message, "4 of 4")
    expect_false(is.na(st$heartbeat_at))
    sb <- brass_job_status(b)
    expect_equal(sb$status, "cancelled"); expect_equal(max(seen), 2); expect_equal(sb$attempts, 1)
    expect_false(brass_job_cancel(b))                                   # already over
    expect_silent(brass_job_progress(0.5))                              # outside a job: nothing happens
  })

  test_that(paste0("[", engine, "] recovery leaves a slow job alone while its worker lives"), {
    local_pool(engine)
    brass_job_setup()
    id <- brass_job_submit("report")
    me <- paste0(Sys.info()[["nodename"]], ":", Sys.getpid())
    brass_execute("UPDATE brass_jobs SET status = 'running', worker = ?, started_at = '2000-01-01 00:00:00' WHERE id = ?", list(me, id))
    if (engine == "postgres") {
      # the worker's lock, held on its own connection as a live worker does
      s <- pg_settings()
      held <- do.call(DBI::dbConnect, c(list(RPostgres::Postgres()), s))
      DBI::dbGetQuery(held, sprintf("SELECT pg_advisory_lock(%.0f)", BrassDB:::job_lock_key(id)))
      expect_equal(brass_job_recover(stale_minutes = 5), 0)
      DBI::dbDisconnect(held)                                           # the worker dies
      Sys.sleep(0.2)
    } else {
      expect_equal(brass_job_recover(stale_minutes = 5), 0)             # this process is alive
      brass_execute("UPDATE brass_jobs SET worker = ? WHERE id = ?", list(paste0(Sys.info()[["nodename"]], ":999999"), id))
    }
    expect_equal(brass_job_recover(stale_minutes = 5), 1)
    expect_equal(brass_job_status(id)$status, "queued")
  })

  test_that(paste0("[", engine, "] an older jobs table gets the new columns from brass_job_setup()"), {
    local_pool(engine)
    brass_execute(sprintf("CREATE TABLE brass_jobs (%s, type TEXT NOT NULL, payload TEXT, status TEXT NOT NULL DEFAULT 'queued', priority INTEGER NOT NULL DEFAULT 0,
      attempts INTEGER NOT NULL DEFAULT 0, max_attempts INTEGER NOT NULL DEFAULT 3, run_after TEXT NOT NULL, result TEXT, error TEXT, worker TEXT,
      clinic_id INTEGER, created_at TEXT NOT NULL, created_by TEXT, started_at TEXT, finished_at TEXT)", id_col(engine)))
    id <- brass_job_submit("report")
    # inside a transaction nothing is altered: the error says what to run
    expect_error(brass_transaction(function() brass_job_status(id)), "brass_job_setup", class = "brassdb_config")
    # outside, a login that may alter the table adds the columns itself
    expect_equal(brass_job_status(id)$cancel_requested, 0L)
    brass_job_setup()
    expect_equal(brass_job_status(id)$progress, NA_real_)
  })
}

test_that("[postgres] three workers in separate processes run each of 60 jobs exactly once", {
  skip_if(!"postgres" %in% test_engines(), "PostgreSQL not configured")
  skip_if_not_installed("callr")
  cfg <- local_pool("postgres")
  brass_job_setup()
  brass_execute("CREATE TABLE job_runs (job_id bigint, worker text)")
  ids <- vapply(1:60, function(i) brass_job_submit("work", list(i = i)), numeric(1))
  ws <- lapply(1:3, function(k) callr::r_bg(function(cfg, k) {
    library(BrassDB)
    brass_pool(cfg)
    brass_job_worker(list(work = function(p, job) {
      brass_execute("INSERT INTO job_runs (job_id, worker) VALUES (?, ?)", list(job$id, paste0("w", k)))
      Sys.sleep(0.02)
      p$i * 2
    }), idle_exit = 1, poll = 0.1, worker = paste0("w", k))
  }, args = list(cfg = cfg, k = k)))
  for (w in ws) w$wait(60000)
  expect_true(all(vapply(ws, function(w) !w$is_alive(), logical(1))))
  runs <- brass_query("SELECT job_id, COUNT(*) AS n FROM job_runs GROUP BY job_id")
  expect_equal(nrow(runs), 60)
  expect_true(all(runs$n == 1))
  expect_equal(brass_query("SELECT COUNT(*) AS n FROM brass_jobs WHERE status = 'done'")$n, 60)
  expect_gt(length(unique(brass_query("SELECT worker FROM job_runs")$worker)), 1)
  expect_equal(brass_job_result(ids[10]), 20)
})
