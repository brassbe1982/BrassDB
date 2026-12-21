seed_invoices <- function(engine) {
  brass_execute(sprintf("CREATE TABLE invoices (%s, client TEXT, total REAL, clinic_id INTEGER)", id_col(engine)))
  for (i in 1:30) brass_execute("INSERT INTO invoices (client, total, clinic_id) VALUES (?, ?, ?)",
                                list(paste("Clinique", c("du Centre", "Sainte-Hélène")[(i %% 2) + 1]), i * 1000, (i %% 2) + 1))
}

for (engine in test_engines()) {
  test_that(paste0("[", engine, "] exports run as jobs and land in the document store"), {
    local_pool(engine)
    store <- withr::local_tempdir()
    brass_job_setup(); brass_document_setup()
    seed_invoices(engine)
    h <- list(brass_export = brass_export_handler(store = store))
    ids <- c(csv = brass_with_actor("comptable", function() brass_export("SELECT client, total FROM invoices ORDER BY id", format = "csv", name = "factures 2027")),
             xlsx = if (requireNamespace("writexl", quietly = TRUE)) brass_export("SELECT * FROM invoices WHERE total > ?", list(15000), format = "xlsx", name = "big"),
             parquet = if (requireNamespace("duckdb", quietly = TRUE)) brass_export("SELECT * FROM invoices", format = "parquet", name = "all"))
    expect_equal(brass_export_result(ids[["csv"]])$status, "queued")
    brass_job_worker(h, idle_exit = 0)
    r <- brass_export_result(ids[["csv"]])
    expect_equal(r$status, "done"); expect_equal(r$rows, 30); expect_equal(r$file, "factures 2027.csv")
    f <- brass_document_get(r$document_id, store = store)
    raw <- readBin(f, "raw", 3)
    expect_identical(raw, as.raw(c(0xEF, 0xBB, 0xBF)))
    back <- utils::read.csv(f, fileEncoding = "UTF-8-BOM")
    expect_equal(nrow(back), 30); expect_true("Clinique Sainte-Hélène" %in% back$client)
    expect_equal(brass_document_info(r$document_id)$created_by, "comptable")
    if ("xlsx" %in% names(ids)) {
      x <- brass_export_result(ids[["xlsx"]]); expect_equal(x$rows, 15)
      expect_equal(brass_document_info(x$document_id)$mime_type, brass_document_types()$mime_type[brass_document_types()$extension == "xlsx"])
    }
    if ("parquet" %in% names(ids)) {
      p <- brass_export_result(ids[["parquet"]]); expect_equal(p$rows, 30)
      dd <- DBI::dbConnect(duckdb::duckdb(shared_home = FALSE)); withr::defer(DBI::dbDisconnect(dd, shutdown = TRUE))
      expect_equal(DBI::dbGetQuery(dd, sprintf("SELECT SUM(total) AS s FROM read_parquet('%s')", brass_document_get(p$document_id, store = store)))$s, sum(1:30) * 1000)
    }
  })
}

test_that("export arguments are checked before a job is queued", {
  local_pool("sqlite")
  brass_job_setup()
  expect_error(brass_export("SELECT 1", format = "pdf"))
  expect_error(brass_export("SELECT 1", name = "../../etc/passwd"), class = "brassdb_config")
  expect_equal(brass_query("SELECT COUNT(*) AS n FROM brass_jobs")$n, 0)
})

test_that("a failed export reports its error", {
  local_pool("sqlite")
  brass_job_setup(); brass_document_setup()
  id <- brass_export("SELECT * FROM no_such_table", name = "x")
  brass_job_worker(list(brass_export = brass_export_handler(store = withr::local_tempdir())), idle_exit = 0, retry_after = 0)
  r <- brass_export_result(id)
  expect_true(r$status %in% c("queued", "failed")); expect_match(r$error, "no_such_table")
})

test_that("CSV cells that a spreadsheet would run as formulas are neutralised", {
  d <- data.frame(name = c("=HYPERLINK(\"http://x\")", "+33 1", "@SUM(A1)", "-2+3", "Awa", "-12.5", NA),
                  n = c(-1, 2, 3, 4, 5, 6, 7), stringsAsFactors = FALSE)
  f <- tempfile(fileext = ".csv")
  BrassDB:::export_write(d, f, "csv")
  back <- utils::read.csv(f, fileEncoding = "UTF-8-BOM", stringsAsFactors = FALSE)
  expect_equal(back$name[1:6], c("'=HYPERLINK(\"http://x\")", "'+33 1", "'@SUM(A1)", "'-2+3", "Awa", "-12.5"))
  expect_equal(back$n, d$n)
})
