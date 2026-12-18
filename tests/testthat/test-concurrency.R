# Phase 1 exit test: 8 R processes write at once, and no acknowledged commit is lost.
# A commit is "acknowledged" when brass_transaction() returned without error.

for (engine in test_engines()) {
  test_that(paste0("[", engine, "] 8 concurrent writer processes lose no acknowledged commit"), {
    skip_on_cran()
    skip_if_not_installed("callr")
    cfg <- local_pool(engine)
    brass_audit_setup()
    brass_execute(sprintf("CREATE TABLE ledger (%s, proc INTEGER NOT NULL, seq INTEGER NOT NULL, debit REAL, credit REAL)",
                          id_col(engine)))
    n_proc <- 8L
    n_tx <- 40L
    worker <- function(cfg, proc, n_tx) {
      BrassDB::brass_pool(cfg)
      on.exit(BrassDB::brass_close())
      acked <- integer()
      failed <- character()
      for (s in seq_len(n_tx)) {
        r <- tryCatch(BrassDB::brass_with_actor(paste0("worker", proc), function() BrassDB::brass_transaction(function() {
          BrassDB::brass_execute("INSERT INTO ledger (proc, seq, debit, credit) VALUES (?, ?, 100, 0)", list(proc, s))
          BrassDB::brass_execute("INSERT INTO ledger (proc, seq, debit, credit) VALUES (?, ?, 0, 100)", list(proc, s))
          BrassDB::brass_audit("posted", "ledger", record_id = s)
          TRUE
        })), error = function(e) conditionMessage(e))
        if (isTRUE(r)) acked <- c(acked, s) else failed <- c(failed, r)
      }
      list(acked = acked, failed = failed, retries = BrassDB::brass_metrics()$retries)
    }
    procs <- lapply(seq_len(n_proc), function(p) callr::r_bg(worker, args = list(cfg = cfg, proc = p, n_tx = n_tx)))
    for (p in procs) p$wait(timeout = 120000)
    res <- lapply(procs, function(p) p$get_result())

    rows <- brass_query("SELECT proc, seq, COUNT(*) AS n, SUM(debit) AS d, SUM(credit) AS c FROM ledger GROUP BY proc, seq")
    acked <- do.call(rbind, lapply(seq_along(res), function(p) if (length(res[[p]]$acked)) data.frame(proc = p, seq = res[[p]]$acked)))
    key <- function(d) paste(d$proc, d$seq)
    # every acknowledged transaction is present, whole and balanced
    expect_true(all(key(acked) %in% key(rows)))
    expect_true(all(rows$n == 2))
    expect_true(all(rows$d == rows$c))
    # nothing appears that was not acknowledged
    expect_true(all(key(rows) %in% key(acked)))
    expect_equal(brass_query("SELECT COUNT(*) AS n FROM brass_audit_log")$n, nrow(acked))
    # with the default busy timeout and retries, every transaction succeeds
    expect_equal(nrow(acked), n_proc * n_tx, info = paste(unlist(lapply(res, `[[`, "failed")), collapse = "\n"))
  })
}
