write_pdf <- function(text = "report") {
  f <- tempfile(fileext = ".pdf")
  writeBin(c(charToRaw("%PDF-1.4\n"), charToRaw(text), charToRaw("\n%%EOF\n")), f)
  f
}

test_that("file types are checked by content, not only by name", {
  expect_true(all(c("pdf", "png", "jpg", "docx", "xlsx", "dcm", "csv") %in% brass_document_types()$extension))
})

for (engine in test_engines()) {
  test_that(paste0("[", engine, "] put, get, deduplicate, delete and reconcile"), {
    local_pool(engine)
    store <- withr::local_tempdir()
    brass_document_setup()
    f <- write_pdf("scan 1")
    d <- brass_with_actor("rh.test", function()
      brass_document_put(f, original_name = "Contrat Mariam.pdf", category = "employee", owner_type = "employee", owner_id = 7, store = store))
    expect_equal(d$sha256, BrassDB:::file_sha256(f))
    expect_match(d$sha256, "^[0-9a-f]{64}$")
    expect_equal(d$mime_type, "application/pdf")
    info <- brass_document_info(d$id)
    expect_equal(info$created_by, "rh.test")
    expect_equal(info$original_name, "Contrat Mariam.pdf")
    p <- brass_document_get(d$id, store = store)
    expect_identical(readBin(p, "raw", 1e4), readBin(f, "raw", 1e4))
    dest <- tempfile(fileext = ".pdf")
    expect_equal(brass_document_get(d$id, dest = dest, store = store), dest)
    # the same content is stored once
    d2 <- brass_document_put(f, original_name = "copie.pdf", store = store)
    expect_equal(d2$sha256, d$sha256)
    expect_length(list.files(file.path(store, "objects"), recursive = TRUE), 1)

    # refused: wrong content for the extension, unknown type, too big, empty
    exe <- tempfile(fileext = ".pdf"); writeBin(as.raw(c(0x4d, 0x5a, 0x90, 0)), exe)
    expect_error(brass_document_put(exe, store = store), class = "brassdb_document_type")
    sh <- tempfile(fileext = ".sh"); writeLines("rm -rf /", sh)
    expect_error(brass_document_put(sh, store = store), class = "brassdb_document_type")
    expect_error(brass_document_put(write_pdf(strrep("x", 5000)), max_bytes = 1000, store = store), class = "brassdb_document")
    empty <- tempfile(fileext = ".txt"); file.create(empty)
    expect_error(brass_document_put(empty, store = store), class = "brassdb_document")
    expect_equal(brass_query("SELECT COUNT(*) AS n FROM brass_documents")$n, 2)

    # soft delete keeps the file; purge removes it once unused
    expect_true(brass_document_delete(d2$id, store = store))
    expect_error(brass_document_get(d2$id, store = store), class = "brassdb_document_missing")
    expect_true(file.exists(p))
    brass_document_delete(d2$id, purge = TRUE, store = store)
    expect_true(file.exists(p))                      # still used by the first document
    brass_document_delete(d$id, purge = TRUE, store = store)
    expect_false(file.exists(p))

    # a damaged file is caught on read and by the reconciliation
    d3 <- brass_document_put(write_pdf("lab result"), store = store)
    p3 <- brass_document_get(d3$id, store = store)
    writeBin(charToRaw("%PDF-tampered"), p3)
    expect_error(brass_document_get(d3$id, store = store), class = "brassdb_document_corrupt")
    r <- brass_document_reconcile(store = store)
    expect_equal(r$corrupt, d3$id)
    unlink(p3)
    r <- brass_document_reconcile(store = store)
    expect_equal(r$missing, d3$id)
  })

  test_that(paste0("[", engine, "] an upload killed between the file write and the commit leaves no document, and reconciliation cleans up"), {
    skip_if_not_installed("callr")
    cfg <- local_pool(engine)
    store <- withr::local_tempdir()
    brass_document_setup()
    f <- write_pdf("killed upload")
    flag <- tempfile()
    child <- callr::r_bg(function(cfg, f, store, flag) {
      library(BrassDB)
      brass_pool(cfg)
      options(brassdb.document_hook = function(stage, sha) {
        if (stage == "before_commit") { writeLines(sha, flag); Sys.sleep(120) }
      })
      brass_document_put(f, store = store)
    }, args = list(cfg = cfg, f = f, store = store, flag = flag))
    withr::defer(if (child$is_alive()) child$kill())
    t0 <- Sys.time()
    while (!file.exists(flag) && child$is_alive() && difftime(Sys.time(), t0, units = "secs") < 60) Sys.sleep(0.1)
    expect_true(file.exists(flag), info = paste(child$read_all_error(), collapse = "\n"))
    sha <- readLines(flag)
    child$kill()
    child$wait(5000)
    Sys.sleep(0.5)

    # the row was never committed; the file is there with no document
    expect_equal(brass_query("SELECT COUNT(*) AS n FROM brass_documents")$n, 0)
    r <- brass_document_reconcile(store = store)
    expect_equal(r$summary$orphans, 1)
    expect_equal(basename(r$orphans), sha)
    # a young orphan is left alone (it may be an upload in progress) ...
    expect_equal(length(brass_document_reconcile(fix = TRUE, store = store)$removed), 0)
    # ... an old one is removed
    r <- brass_document_reconcile(fix = TRUE, grace_minutes = 0, store = store)
    expect_equal(basename(r$removed), sha)
    expect_equal(brass_document_reconcile(store = store)$summary$orphans, 0)

    # the retry succeeds, and every stored document matches its hash
    d <- brass_document_put(f, store = store)
    expect_equal(d$sha256, sha)
    r <- brass_document_reconcile(store = store)
    expect_equal(unlist(r$summary[c("documents", "files", "orphans", "missing", "corrupt")]),
                 c(documents = 1, files = 1, orphans = 0, missing = 0, corrupt = 0))
  })
}

test_that("scan rules refuse files before they become documents, and fail closed", {
  local_pool("sqlite")
  store <- withr::local_tempdir()
  brass_document_setup()
  old <- brass_document_policy(scan = function(path, info) if (grepl("EICAR", paste(readLines(path, warn = FALSE), collapse = ""))) "virus found: Eicar-Test-Signature" else TRUE)
  withr::defer(brass_document_policy(old$scan, old$access))
  ok <- withr::local_tempfile(fileext = ".txt"); writeLines("clean report", ok)
  bad <- withr::local_tempfile(fileext = ".txt"); writeLines("X5O!P%@AP EICAR-STANDARD-ANTIVIRUS-TEST-FILE", bad)
  expect_s3_class(brass_document_put(ok, store = store), "data.frame")
  expect_error(brass_document_put(bad, store = store), "Eicar", class = "brassdb_document_rejected")
  expect_equal(brass_query("SELECT COUNT(*) AS n FROM brass_documents")$n, 1)
  expect_equal(length(list.files(file.path(store, "objects"), recursive = TRUE)), 1L)
  expect_equal(length(list.files(file.path(store, "staging"))), 0L)
  brass_document_policy(scan = function(path, info) stop("clamd not running"))
  expect_error(brass_document_put(ok, original_name = "again.txt", store = store), "scanner failed", class = "brassdb_document_rejected")
})

test_that("access rules decide who opens and deletes a document", {
  local_pool("sqlite")
  store <- withr::local_tempdir()
  brass_document_setup()
  f <- withr::local_tempfile(fileext = ".txt"); writeLines("lab result", f)
  d <- brass_with_actor("dr.ouedraogo", function() brass_document_put(f, owner_type = "patient", owner_id = "17", store = store))
  old <- brass_document_policy(access = function(doc, actor, action)
    identical(actor$username, doc$created_by) || (action == "read" && identical(actor$username, "archives")))
  withr::defer(brass_document_policy(old$scan, old$access))
  expect_true(file.exists(brass_with_actor("dr.ouedraogo", function() brass_document_get(d$id, store = store))))
  expect_true(file.exists(brass_with_actor("archives", function() brass_document_get(d$id, store = store))))
  expect_error(brass_with_actor("caissiere", function() brass_document_get(d$id, store = store)), class = "brassdb_document_forbidden")
  expect_error(brass_document_get(d$id, store = store), class = "brassdb_document_forbidden")
  expect_error(brass_with_actor("archives", function() brass_document_delete(d$id, store = store)), class = "brassdb_document_forbidden")
  expect_true(brass_with_actor("dr.ouedraogo", function() brass_document_delete(d$id, store = store)))
})

test_that("brass_scan_clamav reads ClamAV's exit status", {
  skip_on_os("windows")
  fake <- withr::local_tempfile()
  writeLines(c("#!/bin/sh", "case \"$3\" in *virus*) echo \"$3: Eicar-Test-Signature FOUND\"; exit 1;; *broken*) echo 'cannot connect'; exit 2;; esac; exit 0"), fake)
  Sys.chmod(fake, "755")
  scan <- brass_scan_clamav(fake, args = c("--no-summary", "--fdpass"))
  expect_true(scan("/tmp/clean.txt", list()))
  expect_match(scan("/tmp/virus.txt", list()), "Eicar-Test-Signature FOUND")
  expect_error(scan("/tmp/broken.txt", list()), "status 2")
})

for (engine in test_engines()) {
  test_that(paste0("[", engine, "] document reads, deletes and refusals are audited, with the clinic"), {
    local_pool(engine, clinic_id = 3)
    brass_audit_setup()
    store <- withr::local_tempdir()
    brass_document_setup()
    f <- withr::local_tempfile(fileext = ".txt"); writeLines("lab result", f)
    d <- brass_with_actor("dr.ouedraogo", function() brass_document_put(f, store = store))
    brass_with_actor("archives", function() brass_document_get(d$id, store = store))
    old <- brass_document_policy(access = function(doc, actor, action) !identical(actor$username, "caissiere"))
    withr::defer(brass_document_policy(old$scan, old$access))
    expect_error(brass_with_actor("caissiere", function() brass_document_get(d$id, store = store)), class = "brassdb_document_forbidden")
    brass_with_actor("dr.ouedraogo", function() brass_document_delete(d$id, store = store))
    brass_with_actor("admin", function() brass_document_delete(d$id, purge = TRUE, store = store))
    a <- brass_query("SELECT username, action, module, record_id, record_type, success, clinic_id FROM brass_audit_log ORDER BY id")
    expect_equal(a$action, c("document_stored", "document_read", "document_refused", "document_deleted", "document_purged"))
    expect_equal(a$username, c("dr.ouedraogo", "archives", "caissiere", "dr.ouedraogo", "admin"))
    expect_true(all(a$module == "documents" & a$record_type == "document" & a$record_id == d$id))
    expect_equal(as.logical(a$success), c(TRUE, TRUE, FALSE, TRUE, TRUE))
    expect_true(all(a$clinic_id == 3))
  })

  test_that(paste0("[", engine, "] an older audit table gains clinic_id and its sealed chain still verifies"), {
    local_pool(engine, clinic_id = 2)
    tbl <- "brass_audit_log"
    old_ddl <- if (engine == "sqlite") "CREATE TABLE brass_audit_log (id INTEGER PRIMARY KEY AUTOINCREMENT, timestamp TEXT DEFAULT CURRENT_TIMESTAMP, user_id INTEGER, username TEXT, action TEXT NOT NULL, module TEXT NOT NULL, record_id INTEGER, record_type TEXT, old_value TEXT, new_value TEXT, success INTEGER DEFAULT 1)"
               else "CREATE TABLE brass_audit_log (id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY, timestamp TIMESTAMPTZ NOT NULL DEFAULT now(), user_id BIGINT, username TEXT, action TEXT NOT NULL, module TEXT NOT NULL, record_id BIGINT, record_type TEXT, old_value TEXT, new_value TEXT, success BOOLEAN NOT NULL DEFAULT TRUE)"
    brass_execute(old_ddl)
    brass_audit_chain_setup()
    for (i in 1:3) brass_audit("payment", "caisse", record_id = i)
    expect_true(is.na(brass_query("SELECT * FROM brass_audit_log LIMIT 1")$clinic_id %||% NA))
    brass_audit_seal()
    brass_audit_setup()
    expect_true("clinic_id" %in% names(brass_query("SELECT * FROM brass_audit_log LIMIT 1")))
    brass_audit("payment", "caisse", record_id = 4)
    brass_audit_seal()
    v <- brass_audit_verify()
    expect_true(v$ok); expect_equal(v$checked, 4)
    expect_equal(brass_query("SELECT clinic_id FROM brass_audit_log WHERE record_id = 4")$clinic_id, 2)
    brass_execute("UPDATE brass_audit_log SET clinic_id = 9 WHERE record_id = 4")
    expect_false(brass_audit_verify()$ok)
    brass_execute("UPDATE brass_audit_log SET clinic_id = 9 WHERE record_id = 4")
    brass_execute("UPDATE brass_audit_log SET clinic_id = 2 WHERE record_id = 4")
    brass_execute("UPDATE brass_audit_log SET clinic_id = 5 WHERE record_id = 1")
    expect_false(brass_audit_verify()$ok)
  })
}
