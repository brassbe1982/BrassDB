for (engine in test_engines()) {
  test_that(paste0("[", engine, "] bulk insert loads all rows in one transaction, or none"), {
    local_pool(engine)
    brass_execute(sprintf("CREATE TABLE readings (%s, device TEXT NOT NULL, value DOUBLE PRECISION, taken DATE, kind TEXT)", id_col(engine)))
    d <- data.frame(device = sprintf("d%03d", 1:2500), value = seq_len(2500) / 10, taken = as.Date("2027-01-01") + 0:2499 %% 30,
                    kind = factor(rep(c("a", "b"), 1250)))
    expect_equal(brass_bulk_insert("readings", d, chunk = 1000), 2500L)
    r <- brass_query("SELECT COUNT(*) AS n, SUM(value) AS s, COUNT(DISTINCT kind) AS k, MIN(taken) AS t FROM readings")
    expect_equal(as.numeric(r$n), 2500); expect_equal(r$s, sum(d$value)); expect_equal(as.numeric(r$k), 2)
    expect_equal(as.character(as.Date(r$t)), "2027-01-01")
    # a bad row in the last chunk: nothing of this load stays
    bad <- d[1:1500, ]; bad$device[1400] <- NA
    expect_error(brass_bulk_insert("readings", bad, chunk = 1000), class = "brassdb_error")
    expect_equal(as.numeric(brass_query("SELECT COUNT(*) AS n FROM readings")$n), 2500)
    expect_error(brass_bulk_insert("readings", data.frame(nope = 1)), "no column nope")
    expect_equal(brass_bulk_insert("readings", d[0, ]), 0L)
    # inside a transaction it joins it
    expect_error(brass_transaction(function() { brass_bulk_insert("readings", d[1:10, ]); stop("undo") }), "undo")
    expect_equal(as.numeric(brass_query("SELECT COUNT(*) AS n FROM readings")$n), 2500)
  })
}

if ("postgres" %in% test_engines()) {
  test_that("[postgres] bulk insert uses COPY, and INSERT where clinic scoping applies", {
    cfg <- local_pool("postgres", clinic_id = 1)
    brass_execute("CREATE TABLE kinds (id INTEGER, name TEXT)")
    brass_execute("CREATE TABLE visits (id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY, clinic_id INTEGER NOT NULL DEFAULT 1, fee REAL)")
    brass_clinic_scope("visits")
    role <- paste0(attr(cfg, "schema"), "_bulk")
    pg_admin(sprintf("DROP ROLE IF EXISTS %s", role))
    pg_admin(sprintf("CREATE ROLE %s LOGIN PASSWORD 'bulk_pw'", role))
    withr::defer({ pg_admin(sprintf("DROP OWNED BY %s", role)); pg_admin(sprintf("DROP ROLE IF EXISTS %s", role)) })
    brass_execute(sprintf("GRANT USAGE ON SCHEMA %s TO %s", attr(cfg, "schema"), role))
    brass_execute(sprintf("GRANT SELECT, INSERT ON visits TO %s", role))
    app <- cfg; app$user <- role; app$password <- "bulk_pw"
    brass_pool(app, name = "app"); withr::defer(brass_close("app"))
    expect_false(brass_with_connection(function(con) BrassDB:::bulk_rls_applies(con, "kinds"), pool = "default"))
    expect_equal(brass_bulk_insert("visits", data.frame(clinic_id = 1L, fee = 1:3000), pool = "app"), 3000L)
    expect_error(brass_bulk_insert("visits", data.frame(clinic_id = c(1L, 2L), fee = 1:2), pool = "app"), class = "brassdb_error")
    expect_equal(as.numeric(brass_query("SELECT COUNT(*) AS n FROM visits", pool = "app")$n), 3000)
    expect_true(brass_with_connection(function(con) BrassDB:::bulk_rls_applies(con, "visits"), pool = "app"))
  })
}
