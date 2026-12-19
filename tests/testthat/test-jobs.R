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
