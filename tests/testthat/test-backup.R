for (engine in test_engines()) {
  test_that(paste0("[", engine, "] backup and restore round trip, with verification first"), {
    if (engine == "postgres") skip_if(!nzchar(Sys.which("pg_dump")), "pg_dump not installed")
    local_pool(engine)
    brass_execute(sprintf("CREATE TABLE payments (id %s, amount NUMERIC, note TEXT)", brass_sql_identity()))
    for (i in 1:20) brass_execute("INSERT INTO payments (amount, note) VALUES (?, ?)", list(i * 500, paste("p", i)))
    dir <- withr::local_tempdir()
    bak <- file.path(dir, if (engine == "sqlite") "caims.db" else "caims.dump")
    m <- brass_backup(bak)
    expect_true(file.exists(paste0(bak, ".manifest")))
    expect_match(m$tables, "payments=20")
    expect_error(brass_backup(bak), class = "brassdb_backup")        # never overwrites

    # damage after the backup, then restore
    brass_execute("DELETE FROM payments WHERE id > 5")
    brass_execute("UPDATE payments SET note = 'tampered'")
    r <- brass_restore(bak)
    expect_true(r$restored)
    expect_equal(brass_query("SELECT COUNT(*) AS n FROM payments")$n, 20)
    expect_equal(brass_query("SELECT note FROM payments WHERE id = 1")$note, "p 1")
    expect_true(file.exists(r$safety_backup))                        # the damaged state was kept aside
    # pooled connections still work after the restore
    expect_true(brass_health()$ok)
  })

  test_that(paste0("[", engine, "] a damaged or unverified backup is refused before live data is touched"), {
    if (engine == "postgres") skip_if(!nzchar(Sys.which("pg_dump")), "pg_dump not installed")
    local_pool(engine)
    brass_execute("CREATE TABLE t (v INTEGER)")
    brass_execute("INSERT INTO t (v) VALUES (1)")
    dir <- withr::local_tempdir()
    bak <- file.path(dir, "b.bak")
    brass_backup(bak)
    brass_execute("INSERT INTO t (v) VALUES (2)")
    con <- file(bak, "r+b"); seek(con, 200, rw = "write"); writeBin(as.raw(rep(0xff, 64)), con); close(con)
    expect_error(brass_restore(bak), "checksum", class = "brassdb_backup")
    file.remove(paste0(bak, ".manifest"))
    expect_error(brass_restore(bak), "manifest", class = "brassdb_backup")
    expect_equal(brass_query("SELECT COUNT(*) AS n FROM t")$n, 2)    # untouched
  })
}
