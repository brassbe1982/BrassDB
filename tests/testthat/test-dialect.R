for (engine in test_engines()) {
  test_that(paste0("[", engine, "] dialect helpers produce SQL that runs and agrees across engines"), {
    local_pool(engine)
    brass_execute(sprintf("CREATE TABLE ev (id %s, at %s, flag %s)", brass_sql_identity(),
                          if (engine == "sqlite") "TEXT" else "TIMESTAMPTZ", if (engine == "sqlite") "INTEGER" else "BOOLEAN"))
    brass_execute(sprintf("INSERT INTO ev (at, flag) VALUES (%s, %s)", brass_sql_now(), brass_sql_bool(TRUE)))
    brass_execute(sprintf("INSERT INTO ev (at, flag) VALUES (?, %s)", brass_sql_bool(FALSE)), list("2026-01-15 10:30:00"))
    # the database's own today: SQLite's date('now') is in UTC, Sys.Date() is local
    today <- format(as.Date(brass_query(sprintf("SELECT %s AS d", brass_sql_today()))$d))
    got <- brass_query(sprintf("SELECT %s AS d FROM ev WHERE %s = %s", brass_sql_date("at"), brass_sql_date("at"), brass_sql_today()))
    expect_equal(nrow(got), 1)
    expect_equal(format(as.Date(got$d)), today)
    m <- brass_query(sprintf("SELECT %s AS m FROM ev WHERE flag = %s", brass_sql_period("at", "month"), brass_sql_bool(FALSE)))$m
    expect_equal(m, "2026-01")
    later <- brass_query(sprintf("SELECT %s AS x FROM ev WHERE flag = %s", brass_sql_date_add(brass_sql_date("at"), 20, "day"), brass_sql_bool(FALSE)))$x
    expect_equal(format(as.Date(later)), "2026-02-04")
  })

  test_that(paste0("[", engine, "] brass_upsert inserts, updates in place and can ignore"), {
    local_pool(engine)
    brass_execute(sprintf("CREATE TABLE settings (id %s, key TEXT UNIQUE NOT NULL, value TEXT)", brass_sql_identity()))
    brass_upsert("settings", list(key = "clinic_name", value = "du Centre"), conflict = "key")
    id1 <- brass_query("SELECT id FROM settings")$id
    brass_upsert("settings", list(key = "clinic_name", value = "the first clinic"), conflict = "key")
    s <- brass_query("SELECT id, value FROM settings")
    expect_equal(nrow(s), 1)
    expect_equal(s$value, "the first clinic")
    expect_equal(s$id, id1)                                  # same row, unlike INSERT OR REPLACE
    brass_upsert("settings", list(key = "clinic_name", value = "ignored"), conflict = "key", update = character())
    expect_equal(brass_query("SELECT value FROM settings")$value, "the first clinic")
  })
}
