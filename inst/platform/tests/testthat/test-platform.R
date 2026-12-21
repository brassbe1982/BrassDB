# Smoke tests on a throwaway SQLite database. Run: Rscript tests/testthat.R
root <- normalizePath(file.path("..", ".."), mustWork = FALSE)
if (!file.exists(file.path(root, "app.R"))) root <- normalizePath(".")
suppressPackageStartupMessages({ library(shiny); library(bslib); library(BrassDB) })
old <- setwd(root)   # R/theme.R reads _brand.yml from the platform folder
for (f in list.files("R", pattern = "\\.R$", full.names = TRUE)) source(f, local = TRUE)
setwd(old)

test_that("the platform migrates, records, audits, seals and exports", {
  brass_pool(brass_config("sqlite", path = tempfile(fileext = ".db")))
  on.exit(brass_close(), add = TRUE)
  options(brassdb.document_root = tempfile("store"))
  expect_gte(nrow(brass_migrate(file.path(root, "migrations"))), 3)
  testServer(notes_server, args = list(user = list(username = "tester", roles = "staff")), {
    session$setInputs(text = "first note", add = 1)
  })
  note <- brass_query("SELECT * FROM notes")
  expect_equal(nrow(note), 1)
  # stored in UTC, whatever the server's time zone
  stored <- as.POSIXct(note$created_at, tz = "UTC", format = "%Y-%m-%d %H:%M:%S")
  expect_lt(abs(as.numeric(difftime(Sys.time(), stored, units = "secs"))), 120)
  expect_error(notes_add(list(username = "tester"), "   "))
  expect_gte(brass_audit_seal()$sealed, 1L)   # the note, and the roles set up by the migrations
  expect_true(brass_audit_verify()$ok)
  job <- brass_export("SELECT * FROM notes", format = "csv", name = "notes")
  brass_job_worker(list(brass_export = brass_export_handler()), idle_exit = 0)
  expect_equal(brass_export_result(job)$rows, 1)
})

test_that("every text exists in every language", {
  for (key in names(platform_texts)) expect_setequal(names(platform_texts[[key]]), platform_languages)
  expect_equal(tr("download", "en", "a.csv"), "Download a.csv")
  expect_error(tr("no_such_key", "fr"))
})

test_that("the language of a visit comes from the address, the cookie, the browser, then the default", {
  expect_equal(platform_lang(list(QUERY_STRING = "?lang=en")), "en")
  expect_equal(platform_lang(list(QUERY_STRING = "", HTTP_COOKIE = "a=1; platform_lang=en")), "en")
  expect_equal(platform_lang(list(QUERY_STRING = "", HTTP_ACCEPT_LANGUAGE = "de-DE,en-GB;q=0.8,fr;q=0.5")), "en")
  expect_equal(platform_lang(list(QUERY_STRING = "?lang=xx")), platform_languages[1])
})

test_that("the page of each language is built once and then served from memory", {
  built <- 0
  ui <- platform_ui(function(lang) { built <<- built + 1; platform_page(title = "T", lang = lang, nav_panel("A", "a", value = "a")) })
  r1 <- ui(list(QUERY_STRING = "?lang=fr")); r2 <- ui(list(QUERY_STRING = "?lang=fr")); r3 <- ui(list(QUERY_STRING = "?lang=en"))
  if (inherits(r1, "httpResponse")) {
    expect_equal(built, 2)
    expect_identical(r1$content, r2$content)
    expect_match(r1$content, "lang=\"fr\"", fixed = TRUE); expect_match(r3$content, "lang=\"en\"", fixed = TRUE)
    expect_false(grepl("Secure", r1$headers[["Set-Cookie"]]))
    expect_match(ui(list(QUERY_STRING = "", HTTP_X_FORWARDED_PROTO = "https"))$headers[["Set-Cookie"]], "; Secure", fixed = TRUE)
  } else expect_equal(built, 3)   # this Shiny has no page renderer to reuse
})

test_that("the brand's colors pass WCAG 2.2 AA and the stylesheet is compiled", {
  skip_if(!platform_frontier, "needs BRASS's bslib frontier build")
  expect_no_error(bs_theme_audit(app_theme, error = TRUE))
  skip_if(!dir.exists(file.path(root, "bslib-precompiled")), "run precompile.R")
  expect_gte(length(list.files(file.path(root, "bslib-precompiled"), "\\.min\\.css$")), 1)
})

test_that("without BrassDB.enterprise the page opens on a developer's machine only, or behind a proxy that signs in", {
  local_access <- function(engine = "", header = "") withr::local_envvar(BRASSDB_ENGINE = engine, PLATFORM_TRUSTED_USER_HEADER = header, .local_envir = parent.frame())
  session <- list(user = NULL, request = list(HTTP_X_REMOTE_USER = "awa"))
  local_access(); expect_false(is.null(platform_user(session)))
  local_access("postgres"); expect_null(platform_user(session))                      # a server never trusts whoever opens the page
  local_access("postgres", "X-Remote-User"); expect_equal(platform_user(session)$username, "awa")
  expect_null(platform_user(list(request = list())))
})

test_that("with BrassDB.enterprise: roles from the migration, sign-in, and the admin screens by permission", {
  skip_if(!platform_enterprise, "made without BrassDB.enterprise")
  brass_pool(brass_config("sqlite", path = tempfile(fileext = ".db")))
  on.exit(brass_close(), add = TRUE)
  options(brassdb.document_root = tempfile("store"))
  brass_migrate(file.path(root, "migrations"))
  expect_true(all(c("admin", "staff", "operator", "dpo", "auditor") %in% BrassDB.enterprise::brass_roles()$name))
  pw <- "une phrase assez longue pour le test"
  BrassDB.enterprise::brass_user_create("chef", pw, roles = "admin")
  BrassDB.enterprise::brass_user_create("agent", pw, roles = "staff")
  signed <- NULL
  testServer(function(id) moduleServer(id, function(input, output, session) { s <- platform_sign_in(session, "fr"); signed <<- s }), {
    expect_null(signed$user())
    session$setInputs(`login-username` = "agent", `login-password` = pw, `login-submit` = 1)
    expect_equal(signed$user()$username, "agent")
    expect_false(platform_can(signed$user(), platform_permissions[["users"]]))
    expect_false(platform_can(signed$user(), platform_permissions[["cockpit"]]))
  })
  chef <- BrassDB.enterprise:::user_object(BrassDB.enterprise:::get_user("chef", "default"), "default")
  for (p in platform_permissions) expect_true(platform_can(chef, p), info = p)
  expect_length(platform_admin_panels("fr"), 4)
})
