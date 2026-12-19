# A small SQLite database with the problems CAIMS has: mixed storage types,
# R Date and POSIXct numbers, 0/1 flags, REAL money, empty date strings, and
# a foreign key that old data breaks.
make_legacy_sqlite <- function(path) {
  con <- DBI::dbConnect(RSQLite::SQLite(), path)
  on.exit(DBI::dbDisconnect(con))
  DBI::dbExecute(con, "CREATE TABLE users (id INTEGER PRIMARY KEY AUTOINCREMENT, username TEXT UNIQUE NOT NULL,
                       is_active INTEGER DEFAULT 1, last_login DATETIME, created_at DATETIME DEFAULT CURRENT_TIMESTAMP)")
  DBI::dbExecute(con, "CREATE TABLE invoices (id INTEGER PRIMARY KEY AUTOINCREMENT, user_id INTEGER, invoice_date DATE,
                       total_amount REAL NOT NULL, ratio REAL, note TEXT, odd INTEGER,
                       FOREIGN KEY (user_id) REFERENCES users(id))")
  DBI::dbExecute(con, "CREATE INDEX idx_inv_date ON invoices (invoice_date)")
  DBI::dbExecute(con, "INSERT INTO users (username, is_active, last_login) VALUES ('a', 1, '2026-01-02 08:00:00'), ('b', 0, 1768325943.94)")
  DBI::dbExecute(con, "INSERT INTO invoices (user_id, invoice_date, total_amount, ratio, note, odd) VALUES
                       (1, '2026-01-02', 18000, 0.333333, 'Libellé ; caisse', 5),
                       (2, 20451, 30000.5, NULL, NULL, 'x'),
                       (99, '', 1250, 1.5, 'orphan user', 7)")
  invisible(path)
}

if ("postgres" %in% test_engines()) {
  test_that("[postgres] translate and copy a legacy SQLite database with matching checksums", {
    src <- withr::local_tempfile(fileext = ".db")
    make_legacy_sqlite(src)
    BrassDB::brass_pool(BrassDB::brass_config("sqlite", path = src, foreign_keys = FALSE), name = "legacy", replace = TRUE)
    withr::defer(BrassDB::brass_close("legacy"))
    local_pool("postgres")

    sch <- brass_translate_schema("legacy")
    ty <- stats::setNames(sch$columns$target_type, paste(sch$columns$table, sch$columns$column, sep = "."))
    expect_equal(ty[["users.is_active"]], "BOOLEAN")
    expect_equal(ty[["users.last_login"]], "TIMESTAMPTZ")
    expect_equal(ty[["invoices.invoice_date"]], "DATE")
    expect_equal(ty[["invoices.total_amount"]], "NUMERIC(18,2)")
    expect_equal(ty[["invoices.ratio"]], "DOUBLE PRECISION")
    expect_equal(ty[["invoices.odd"]], "TEXT")              # INTEGER column holding text
    expect_true(any(grepl("R Date numbers", sch$notes)))
    expect_true(any(grepl("R POSIXct numbers", sch$notes)))
    f <- withr::local_tempfile(fileext = ".sql")
    brass_write_schema(sch, f)
    expect_true(file.exists(sub("\\.sql$", "_columns.csv", f)))

    rep <- brass_copy_database("legacy", "default", schema = sch)
    expect_true(all(rep$match))
    expect_equal(rep$target_rows[rep$table == "invoices"], 3L)
    expect_equal(rep$fk_not_valid[rep$table == "invoices"], "fk_invoices_0")
    inv <- brass_query("SELECT invoice_date, total_amount, note FROM invoices ORDER BY id")
    expect_equal(format(inv$invoice_date), c("2026-01-02", "2025-12-29", NA))
    expect_equal(inv$note[1], "Libellé ; caisse")
    expect_equal(brass_query("SELECT is_active FROM users ORDER BY id")$is_active, c(TRUE, FALSE))
    # identity continues after the copied ids
    expect_equal(brass_insert("users", list(username = "c")), 3)
    # the checksum notices a changed value
    tc <- sch$columns[sch$columns$table == "invoices", ]
    before <- brass_table_checksum("invoices", "default", tc)
    brass_execute("UPDATE invoices SET total_amount = total_amount + 1 WHERE id = 1")
    expect_false(identical(brass_table_checksum("invoices", "default", tc), before))
  })
}

test_that("a value that cannot be converted stops the copy with brassdb_copy", {
  tc <- data.frame(column = "d", target_type = "DATE", stringsAsFactors = FALSE)
  expect_error(BrassDB:::convert_for_target(data.frame(d = c("2026-01-01", "not a date")), tc, "t"), class = "brassdb_copy")
})
