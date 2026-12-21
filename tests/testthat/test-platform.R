test_that("a new platform is written with its parts and placeholders filled", {
  p <- file.path(withr::local_tempdir(), "pharma")
  brass_new_platform(p, "pharma", "Pharmacie Centrale", enterprise = FALSE, frontier = FALSE)
  f <- list.files(p, recursive = TRUE, all.files = TRUE)
  expect_true("platform_enterprise <- FALSE" %in% readLines(file.path(p, "R", "access.R")))
  expect_true(all(c("admin.R", "migrations/0006_enterprise.R") %in% f))
  for (x in c("app.R", "worker.R", "R/db.R", "R/mod_notes.R", "R/mod_reports.R", "migrations/0001_brass_core.R",
              "deploy/pack.R", "tests/testthat/test-platform.R", ".gitignore", "README.md", "VERSION",
              "_brand.yml", "precompile.R", "R/theme.R", "R/i18n.R", "R/access.R", "R/svc_notes.R", ".Renviron.example",
              "checks/start_test_app.R"))
    expect_true(x %in% f, info = x)
  # written with LF line endings on every platform
  expect_false(any(vapply(file.path(p, f), function(x) any(readBin(x, "raw", file.size(x)) == as.raw(13)), logical(1))))
  # the standard: frontier shell and brand theme, no fixed language, times in UTC, SQL only in services
  expect_true(any(grepl("page_app_shell", readLines(file.path(p, "R", "theme.R")), fixed = TRUE)))
  expect_true(any(grepl("bs_theme_frontier(brand = \"_brand.yml\"", readLines(file.path(p, "R", "theme.R")), fixed = TRUE)))
  mods <- unlist(lapply(file.path(p, "R", c("mod_notes.R", "mod_reports.R")), readLines))
  expect_false(any(grepl("brass_(insert|execute|transaction)\\(|format\\(Sys.time", mods)))
  expect_true(any(grepl("tz = \"UTC\"", readLines(file.path(p, "R", "svc_notes.R")), fixed = TRUE)))
  expect_true(any(grepl("brass_core_scope", readLines(file.path(p, "migrations", "0003_notes_live_and_scope.R")))))
  all <- unlist(lapply(file.path(p, f), readLines, warn = FALSE))
  expect_false(any(grepl("{{", all, fixed = TRUE)))
  expect_true(any(grepl("Pharmacie Centrale", readLines(file.path(p, "app.R")))))
  expect_true(any(grepl("brass_clinic_scope", readLines(file.path(p, "migrations", "0003_notes_live_and_scope.R")))))
  expect_true(any(grepl("BRASSDB_CLINIC_ID", readLines(file.path(p, "deploy", "pack.R")), fixed = TRUE)))
  for (x in grep("\\.R$", f, value = TRUE)) expect_silent(parse(file.path(p, x)))
  expect_error(brass_new_platform(p, "pharma"), class = "brassdb_config")
  expect_error(brass_new_platform(tempfile(), "Bad Name"), class = "brassdb_config")
  q <- brass_new_platform(file.path(withr::local_tempdir(), "solo"), "solo", clinics = FALSE, frontier = FALSE)
  expect_false(any(grepl("brass_core_scope(", readLines(file.path(q, "migrations", "0003_notes_live_and_scope.R")), fixed = TRUE)))
  expect_false(any(grepl("brass_clinic_scope(", readLines(file.path(q, "migrations", "0003_notes_live_and_scope.R")), fixed = TRUE)))
})

test_that("the new platform's own tests pass on SQLite, with and without BrassDB.enterprise", {
  skip_on_cran()
  skip_if_not_installed("callr"); skip_if_not_installed("bslib"); skip_if_not_installed("shiny")
  skip_if_not_installed("brand.yml")
  for (ent in c(FALSE, if (nzchar(system.file(package = "BrassDB.enterprise"))) TRUE)) {
    p <- file.path(withr::local_tempdir(), "pharma")
    brass_new_platform(p, "pharma", enterprise = ent)
    out <- callr::rscript(file.path(p, "tests", "testthat.R"), wd = p, show = FALSE, fail_on_status = FALSE)
    expect_equal(out$status, 0, info = paste(ent, out$stderr))
    expect_match(out$stdout, "FAIL 0")
  }
})

test_that("[postgres] the platform's migrations give the app login clinic scoping and a sealed audit log", {
  skip_on_cran()
  skip_if(!"postgres" %in% test_engines(), "PostgreSQL not configured")
  p <- file.path(withr::local_tempdir(), "pharma")
  ent <- nzchar(system.file(package = "BrassDB.enterprise"))
  brass_new_platform(p, "pharma", enterprise = ent, frontier = FALSE)
  tag <- paste(sample(letters, 6, TRUE), collapse = "")
  owner <- paste0("pf", tag, "_owner"); app <- paste0("pf", tag, "_app"); schema <- paste0("pf", tag)
  pg_admin(sprintf("CREATE ROLE %s LOGIN PASSWORD 'ownerpw'", owner))
  pg_admin(sprintf("CREATE ROLE %s LOGIN PASSWORD 'apppw'", app))
  ask <- paste0("pf", tag, "_ask")   # as the pack's roles script makes it
  pg_admin(sprintf("CREATE ROLE %s NOLOGIN", ask)); pg_admin(sprintf("GRANT %s TO %s", ask, app))
  pg_admin(sprintf("CREATE SCHEMA %s AUTHORIZATION %s", schema, owner))
  pg_admin(sprintf("GRANT USAGE ON SCHEMA %s TO %s", schema, app))
  pg_admin(sprintf("ALTER DEFAULT PRIVILEGES FOR ROLE %s IN SCHEMA %s GRANT SELECT, INSERT, UPDATE, DELETE ON TABLES TO %s", owner, schema, app))
  pg_admin(sprintf("ALTER DEFAULT PRIVILEGES FOR ROLE %s IN SCHEMA %s GRANT USAGE, SELECT ON SEQUENCES TO %s", owner, schema, app))
  withr::defer({
    pg_admin(sprintf("DROP SCHEMA %s CASCADE", schema))
    for (r in c(app, owner, ask)) { pg_admin(sprintf("DROP OWNED BY %s", r)); pg_admin(sprintf("DROP ROLE %s", r)) }
  })
  s <- pg_settings()
  conf <- function(user, pw, clinic = NULL) brass_config("postgres", host = s$host, port = s$port, dbname = s$dbname,
                                                       user = user, password = pw, clinic_id = clinic,
                                                       options = paste0("-c search_path=", schema))
  brass_pool(conf(owner, "ownerpw"), name = "owner"); withr::defer(brass_close("owner"))
  expect_gte(nrow(brass_migrate(file.path(p, "migrations"), pool = "owner")), 4)
  # the assistant's role reads the notes and nothing else
  expect_true(brass_query("SELECT has_table_privilege(?, 'notes', 'SELECT') AS s", list(ask), pool = "owner")$s)
  expect_false(brass_query("SELECT has_table_privilege(?, 'notes', 'INSERT') AS s", list(ask), pool = "owner")$s)
  if (ent) {
    # the sign-in tables of BrassDB.enterprise: the app signs people in, never rewrites the login history
    priv <- function(t, p) brass_query("SELECT has_table_privilege(?, ?, ?) AS s", list(app, t, p), pool = "owner")$s
    expect_true(priv("brass_users", "UPDATE")); expect_true(priv("brass_logins", "INSERT")); expect_false(priv("brass_logins", "DELETE"))
    expect_true(priv("brass_legal_holds", "INSERT")); expect_false(priv("brass_retention_log", "UPDATE"))
    expect_true("operator" %in% brass_query("SELECT name FROM brass_roles", pool = "owner")$name)
  }
  for (cl in 1:2) {
    nm <- paste0("c", cl)
    brass_pool(conf(app, "apppw", clinic = cl), name = nm); withr::defer(brass_close(nm))
    brass_with_actor("agent", function() brass_transaction(function() {
      id <- brass_insert("notes", list(body = paste("note of clinic", cl), created_by = "agent",
                                       created_at = "2027-01-02 08:00:00", updated_at = "2027-01-02 08:00:00"), pool = nm)
      brass_audit("note_added", "notes", record_id = id, pool = nm)
      brass_emit("note.added", list(id = id), pool = nm)
    }, pool = nm))
  }
  expect_equal(brass_query("SELECT body FROM notes", pool = "c1")$body, "note of clinic 1")
  expect_equal(brass_query("SELECT body FROM notes", pool = "c2")$body, "note of clinic 2")
  expect_gte(brass_audit_seal(pool = "c1")$sealed, 2L)   # the notes, and the roles the migrations set up
  expect_true(brass_audit_verify(pool = "c1")$ok)
  expect_error(brass_execute("DELETE FROM brass_audit_log", pool = "c1"))
  expect_equal(brass_outbox_dispatch(list("note.added" = function(p, e) TRUE), pool = "c1")$done, 2L)
})
