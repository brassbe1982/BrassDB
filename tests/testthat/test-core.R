for (engine in test_engines()) {

  test_that(paste0("[", engine, "] pool opens with engine defaults applied"), {
    local_pool(engine)
    expect_equal(brass_pools(), "default")
    if (engine == "sqlite") {
      expect_equal(tolower(brass_query("PRAGMA journal_mode")[[1]]), "wal")
      expect_equal(brass_query("PRAGMA foreign_keys")[[1]], 1L)
      expect_equal(brass_query("PRAGMA busy_timeout")[[1]], 5000L)
    } else {
      expect_equal(brass_query("SHOW statement_timeout")[[1]], "30s")
      expect_equal(brass_query("SHOW lock_timeout")[[1]], "10s")
      expect_equal(brass_query("SHOW idle_in_transaction_session_timeout")[[1]], "1min")
      expect_equal(brass_query("SHOW application_name")[[1]], "BrassDB")
    }
    expect_error(brass_pool(brass_config("sqlite", path = tempfile())), class = "brassdb_config")
  })

  test_that(paste0("[", engine, "] query, execute and insert use parameters"), {
    local_pool(engine)
    brass_execute(sprintf("CREATE TABLE patients (%s, full_name TEXT NOT NULL, phone TEXT UNIQUE)", id_col(engine)))
    id1 <- brass_insert("patients", list(full_name = "Awa O'Brien", phone = "+226 70 00 00 01"))
    id2 <- brass_insert("patients", list(full_name = "Ibrahim ?", phone = "+226 70 00 00 02"))
    expect_equal(as.integer(id2), as.integer(id1) + 1L)
    n <- brass_execute("UPDATE patients SET phone = ? WHERE id = ?", list("+226 70 00 00 09", id1))
    expect_equal(n, 1)
    got <- brass_query("SELECT full_name FROM patients WHERE phone = ?", list("+226 70 00 00 09"))
    expect_equal(got$full_name, "Awa O'Brien")
    # a hostile value stays a value
    evil <- "x'); DROP TABLE patients; --"
    expect_equal(nrow(brass_query("SELECT * FROM patients WHERE full_name = ?", list(evil))), 0)
    expect_equal(nrow(brass_query("SELECT * FROM patients")), 2)
    expect_error(brass_insert("patients", list(full_name = "Dup", phone = "+226 70 00 00 02")),
                 class = "brassdb_constraint")
    expect_error(brass_query("SELECT * FROM no_such_table"), class = "brassdb_sql")
    expect_match(brass_ident("odd name"), "^[\"`]odd name[\"`]$")
  })

  test_that(paste0("[", engine, "] transactions commit, roll back and nest with savepoints"), {
    local_pool(engine)
    brass_execute(sprintf("CREATE TABLE ledger (%s, piece TEXT, debit REAL, credit REAL)", id_col(engine)))
    post <- function(piece, amt) {
      brass_execute("INSERT INTO ledger (piece, debit, credit) VALUES (?, ?, 0)", list(piece, amt))
      brass_execute("INSERT INTO ledger (piece, debit, credit) VALUES (?, 0, ?)", list(piece, amt))
    }
    res <- brass_transaction(function() { post("P1", 100); expect_true(brass_in_transaction()); "done" })
    expect_equal(res, "done")
    expect_false(brass_in_transaction())
    expect_equal(nrow(brass_query("SELECT * FROM ledger")), 2)

    expect_error(brass_transaction(function() { post("P2", 50); stop("card declined") }), "card declined")
    expect_equal(nrow(brass_query("SELECT * FROM ledger WHERE piece = 'P2'")), 0)

    brass_transaction(function() {
      post("P3", 10)
      expect_error(brass_transaction(function() { post("P4", 20); stop("inner fails") }), "inner fails")
      post("P5", 30)
    })
    pieces <- sort(unique(brass_query("SELECT piece FROM ledger")$piece))
    expect_equal(pieces, c("P1", "P3", "P5"))
    m <- brass_metrics()
    expect_gte(m$commits, 2)
    expect_gte(m$rollbacks, 1)
  })

  test_that(paste0("[", engine, "] statements inside a transaction share one connection"), {
    local_pool(engine, pool_max = 2)
    brass_execute(sprintf("CREATE TABLE t (%s, v INTEGER)", id_col(engine)))
    brass_transaction(function(con) {
      brass_execute("INSERT INTO t (v) VALUES (?)", list(1L))
      # uncommitted row is visible on the pinned connection
      expect_equal(brass_query("SELECT COUNT(*) AS n FROM t")$n, 1)
      brass_with_connection(function(c2) expect_identical(c2, con))
    })
  })

  test_that(paste0("[", engine, "] audit rows commit and roll back with their change"), {
    local_pool(engine)
    brass_audit_setup()
    brass_execute(sprintf("CREATE TABLE invoices (%s, total REAL)", id_col(engine)))
    brass_with_actor(list(username = "caissiere.test", user_id = 7L), function() {
      brass_transaction(function() {
        id <- brass_insert("invoices", list(total = 5000))
        brass_audit("invoice_created", "caisse", record_id = id, record_type = "invoice",
                    new_value = list(total = 5000), require_transaction = TRUE)
      })
      expect_error(brass_transaction(function() {
        id <- brass_insert("invoices", list(total = 9999))
        brass_audit("invoice_created", "caisse", record_id = id, record_type = "invoice")
        stop("printer jammed")
      }), "printer jammed")
    })
    a <- brass_query("SELECT * FROM brass_audit_log")
    expect_equal(nrow(a), 1)
    expect_equal(a$username, "caissiere.test")
    expect_equal(as.integer(a$user_id), 7L)
    expect_equal(a$new_value, "total=5000")
    expect_equal(nrow(brass_query("SELECT * FROM invoices")), 1)
    expect_error(brass_audit("x", "y", require_transaction = TRUE), class = "brassdb_audit")
    # a failing audit write fails the transaction instead of being discarded
    brass_execute("DROP TABLE brass_audit_log")
    expect_error(brass_transaction(function() {
      brass_insert("invoices", list(total = 1))
      brass_audit("invoice_created", "caisse")
    }), class = "brassdb_error")
    expect_equal(nrow(brass_query("SELECT * FROM invoices")), 1)
  })

  test_that(paste0("[", engine, "] health and metrics report the pool"), {
    local_pool(engine)
    for (i in 1:5) brass_query("SELECT 1 AS x")
    h <- brass_health()
    expect_true(h$ok)
    expect_equal(h$engine, engine)
    m <- brass_metrics()
    expect_gte(m$queries, 6)
    expect_false(is.na(m$query_ms_p95))
    try(brass_query("SELECT * FROM nope"), silent = TRUE)
    expect_match(brass_metrics()$error_classes, "brassdb_sql=1")
    brass_metrics_write("brass_metrics")
    expect_equal(nrow(brass_query("SELECT * FROM brass_metrics")), 1)
    brass_metrics_reset()
    expect_equal(brass_metrics()$queries, 0L)
  })

  test_that(paste0("[", engine, "] an exhausted pool raises brassdb_pool_exhausted after the timeout"), {
    local_pool(engine, pool_max = 1, pool_min = 0, checkout_timeout = 0.3)
    t0 <- Sys.time()
    expect_error(brass_with_connection(function(con) brass_with_connection(function(c2) NULL)),
                 class = "brassdb_pool_exhausted")
    expect_gte(as.numeric(difftime(Sys.time(), t0, units = "secs")), 0.3)
    expect_match(brass_metrics()$error_classes, "brassdb_pool_exhausted=1")
    # the pool recovers once the connection is back
    expect_equal(brass_query("SELECT 1 AS x")$x, 1)
  })
}

test_that("the wrong pool name raises brassdb_no_pool", {
  expect_error(brass_query("SELECT 1", pool = "nope"), class = "brassdb_no_pool")
})
