# Smoke test: migrations, a note through the module, its audit row sealed,
# and an export, on a throwaway SQLite database. Run: Rscript tests/testthat.R
root <- normalizePath(file.path("..", ".."), mustWork = FALSE)
if (!file.exists(file.path(root, "app.R"))) root <- normalizePath(".")
suppressPackageStartupMessages({ library(shiny); library(BrassDB) })
for (f in list.files(file.path(root, "R"), pattern = "\\.R$", full.names = TRUE)) source(f, local = TRUE)

test_that("the platform migrates, records, audits, seals and exports", {
  brass_pool(brass_config("sqlite", path = tempfile(fileext = ".db")))
  on.exit(brass_close(), add = TRUE)
  options(brassdb.document_root = tempfile("store"))
  expect_gte(nrow(brass_migrate(file.path(root, "migrations"))), 3)
  testServer(notes_server, args = list(user = list(username = "tester", roles = "staff")), {
    session$setInputs(text = "first note", add = 1)
  })
  expect_equal(brass_query("SELECT COUNT(*) AS n FROM notes")$n, 1)
  expect_equal(brass_audit_seal()$sealed, 1L)
  expect_true(brass_audit_verify()$ok)
  job <- brass_export("SELECT * FROM notes", format = "csv", name = "notes")
  brass_job_worker(list(brass_export = brass_export_handler()), idle_exit = 0)
  expect_equal(brass_export_result(job)$rows, 1)
})
