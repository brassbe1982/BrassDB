# The assistant (brass_chat): SQL guard, governed source, clinic scoping,
# privacy, log. No test calls a real model: tools are called directly, as
# the model would call them.

skip_if_no_querychat <- function() {
  skip_if_not_installed("querychat", "0.4.2")
  skip_if_not_installed("shiny")
}

chat_fixture <- function(engine, env = parent.frame()) {
  cfg <- local_pool(engine, env = env)
  idc <- id_col(engine)
  brass_execute(sprintf("CREATE TABLE doctors (%s, name TEXT NOT NULL, service TEXT)", idc))
  brass_execute(sprintf("CREATE TABLE visits (%s, clinic_id INTEGER NOT NULL DEFAULT 1, doctor_id INTEGER REFERENCES doctors(id), day TEXT, patient TEXT, fee REAL)", idc))
  brass_execute(sprintf("CREATE TABLE salaries (%s, doctor_id INTEGER, amount REAL)", idc))
  brass_execute("INSERT INTO doctors (name, service) VALUES ('Ouedraogo', 'pediatrics'), ('Kabore', 'surgery')")
  brass_execute("INSERT INTO visits (clinic_id, doctor_id, day, patient, fee) VALUES
    (1, 1, '2027-01-02', 'Awa Sanou', 5000), (1, 2, '2027-01-02', 'Issa Traore', 15000),
    (2, 1, '2027-01-03', 'Mariam Zongo', 5000)")
  brass_execute("INSERT INTO salaries (doctor_id, amount) VALUES (1, 900000)")
  brass_chat_setup()
  cfg
}

with_chat_context <- function(code, actor = "ama", clinic_id = NULL, question = "test question") {
  s <- shiny::MockShinySession$new()
  cx <- new.env()
  cx$actor <- actor
  cx$clinic_id <- clinic_id
  cx$session <- "test"
  cx$question <- question
  s$userData$brass_chat_context <- cx
  shiny::withReactiveDomain(s, code)
}

test_that("the guard accepts read-only questions", {
  ok <- c(
    "SELECT * FROM visits",
    "select count(*) as n from visits where patient like '%delete%' -- drop table x",
    "WITH t AS (SELECT doctor_id, SUM(fee) AS s FROM visits GROUP BY doctor_id) SELECT * FROM t ORDER BY s DESC;",
    "(SELECT day FROM visits) UNION (SELECT day FROM visits)",
    "SELECT v.*, d.name FROM visits v JOIN doctors d ON d.id = v.doctor_id /* set role */",
    "SELECT \"comment\", owner FROM visits",
    "SELECT * FROM visits WHERE fee > $1")
  for (q in ok) expect_silent(brass_chat_check_sql(q, allowed = c("visits", "doctors"), hidden = "salaries"))
})

test_that("the guard refuses writes, tricks and hidden tables", {
  bad <- c(
    "DELETE FROM visits",
    "UPDATE visits SET fee = 0",
    "SELECT 1; DROP TABLE visits",
    "WITH gone AS (DELETE FROM visits RETURNING *) SELECT * FROM gone",
    "SELECT * INTO copy_of_visits FROM visits",
    "SELECT * FROM visits FOR UPDATE",
    "SELECT * FROM visits FOR SHARE",
    "SELECT set_config('brass.clinic_id', '2', true), * FROM visits",
    "SELECT pg_read_file('/etc/passwd')",
    "SELECT * FROM pg_catalog.pg_authid",
    "SELECT * FROM salaries",
    "SELECT * FROM \"salaries\"",
    "SELECT * FROM brass_chat_log",
    "SELECT * FROM visits WHERE patient = $$x$$",
    "SELECT * FROM U&\"\\0073alaries\"",
    "SELECT query_to_xml('select * from salaries', true, true, '')",
    "SELECT * FROM read_csv('/etc/passwd')",
    "SELECT name FROM sqlite_master",
    "PRAGMA table_info(visits)",
    "COPY visits TO '/tmp/x'",
    "SELECT pg_sleep(100)",
    "")
  for (q in bad) {
    expect_error(brass_chat_check_sql(q, allowed = c("visits", "doctors"), hidden = "salaries"),
                 class = "brassdb_chat_refused", info = q)
  }
  expect_error(brass_chat_check_sql("SELECT * FROM main.visits", allowed = "visits", engine = "sqlite"),
               class = "brassdb_chat_refused")
})

for (engine in test_engines()) {
  test_that(paste("the source reads, scopes and logs on", engine), {
    skip_if_no_querychat()
    chat_fixture(engine)
    spec <- brass_chat_source_spec(c("visits", "doctors"))
    src <- brass_chat_source("visits", spec)
    expect_s3_class(src, "DataSource")
    expect_equal(src$get_db_type(), if (engine == "sqlite") "SQLite" else "PostgreSQL")
    df <- with_chat_context(src$execute_query("SELECT doctor_id, SUM(fee) AS total FROM visits GROUP BY doctor_id ORDER BY doctor_id"))
    expect_equal(nrow(df), 2)
    # refused statements never reach the database, and are logged
    expect_error(with_chat_context(src$execute_query("SELECT * FROM salaries")), class = "brassdb_chat_refused")
    expect_error(with_chat_context(src$execute_query("DELETE FROM visits")), class = "brassdb_chat_refused")
    expect_equal(brass_query("SELECT COUNT(*) AS n FROM visits")$n, 3)
    log <- brass_chat_history()
    expect_true(all(c("ok", "refused") %in% log$status))
    expect_equal(unique(log$username), "ama")
    expect_true("test question" %in% log$question)
    # with privacy a summary may replace the table; without, a filter keeps every column
    expect_named(with_chat_context(src$test_query("SELECT id FROM visits", require_all_columns = TRUE)), "id")
    open_src <- brass_chat_source("visits", brass_chat_source_spec("visits", privacy = FALSE))
    expect_error(with_chat_context(open_src$test_query("SELECT id FROM visits", require_all_columns = TRUE)),
                 class = "querychat_missing_columns_error")
    expect_equal(nrow(with_chat_context(src$test_query("SELECT * FROM visits WHERE fee > 6000", TRUE))), 1)
  })

  test_that(paste("writes fail even when the guard is bypassed on", engine), {
    skip_if_no_querychat()
    chat_fixture(engine)
    spec <- brass_chat_source_spec("visits")
    expect_error(BrassDB:::chat_run(spec, "DELETE FROM visits", kind = "query", check = FALSE), class = "brassdb_chat_error")
    expect_equal(brass_query("SELECT COUNT(*) AS n FROM visits")$n, 3)
    # the connection is usable for writes again afterwards
    brass_execute("UPDATE visits SET fee = fee WHERE id = 1")
    expect_true(TRUE)
  })

  test_that(paste("clinic scoping applies to generated SQL on", engine), {
    skip_if_no_querychat()
    cfg <- chat_fixture(engine)
    role <- NULL
    if (engine == "postgres") {
      brass_clinic_scope("visits")
      role <- paste0("ask_", attr(cfg, "schema"))
      withr::defer({ pg_admin(sprintf("DROP OWNED BY %s", role)); pg_admin(sprintf("DROP ROLE IF EXISTS %s", role)) })
      brass_chat_setup(tables = c("visits", "doctors"), role = role)
    }
    spec <- brass_chat_source_spec(c("visits", "doctors"), role = role)
    src <- brass_chat_source("visits", spec)
    one <- with_chat_context(src$execute_query("SELECT * FROM visits"), clinic_id = 1)
    two <- with_chat_context(src$execute_query("SELECT * FROM visits"), clinic_id = 2)
    expect_setequal(one$patient, c("Awa Sanou", "Issa Traore"))
    expect_equal(two$patient, "Mariam Zongo")
    if (engine == "postgres") {
      # the role cannot read a table it was not granted, even past the guard
      expect_error(with_chat_context(BrassDB:::chat_run(spec, "SELECT * FROM salaries", kind = "query", check = FALSE), clinic_id = 1),
                   class = "brassdb_chat_error")
    }
  })

  test_that(paste("privacy keeps values out of the schema on", engine), {
    skip_if_no_querychat()
    chat_fixture(engine)
    dict <- list(tables = list(doctors = list(description = "One row per doctor.",
                 columns = list(list(name = "service", description = "Department", values = c("pediatrics", "surgery"))))))
    spec <- brass_chat_source_spec(c("visits", "doctors"))
    spec$dict <- dict
    s <- with_chat_context(brass_chat_source("visits", spec)$get_schema_result()$text)
    expect_match(s, "patient")
    expect_no_match(s, "Awa|Sanou|Range")
    d <- with_chat_context(brass_chat_source("doctors", spec)$get_schema_result()$text)
    expect_match(d, "'pediatrics', 'surgery'")
    expect_no_match(d, "Ouedraogo")
    spec_open <- brass_chat_source_spec("doctors", privacy = FALSE)
    o <- with_chat_context(brass_chat_source("doctors", spec_open)$get_schema_result()$text)
    expect_match(o, "Ouedraogo")
  })

  test_that(paste("brass_chat() serves df(), sql() and title() through the tools on", engine), {
    skip_if_no_querychat()
    skip_if_not_installed("ellmer")
    chat_fixture(engine)
    client <- ellmer::chat_openai(credentials = function() "test-key-not-used", model = "gpt-4.1")
    qc <- suppressWarnings(brass_chat(c("visits", "doctors"), client = client, language = "fr"))
    expect_s3_class(qc, "QueryChat")
    expect_setequal(qc$table_names(), c("visits", "doctors"))
    shiny::testServer(function(input, output, session) {
      vals <- brass_chat_server(qc, actor = "chef", clinic_id = 1)
      session$userData$vals <- vals
    }, {
      vals <- session$userData$vals
      tools <- vals$client$get_tools()
      expect_true("querychat_update_dashboard" %in% names(tools))
      expect_false("querychat_query" %in% names(tools))     # privacy on
      res <- tools$querychat_update_dashboard(query = "SELECT * FROM visits WHERE fee > 6000",
                                              title = "Visites > 6000", table = "visits")
      expect_null(res@error)
      session$flushReact()
      v <- vals$table("visits")
      expect_equal(v$title(), "Visites > 6000")
      expect_match(v$sql(), "fee > 6000")
      expect_equal(nrow(v$df()), 1)
      # with privacy a summary goes through the same tool, to the screen only
      sm <- tools$querychat_update_dashboard(query = "SELECT doctor_id, SUM(fee) AS total FROM visits GROUP BY doctor_id",
                                             title = "Recettes par m\u00e9decin", table = "visits")
      expect_null(sm@error)
      expect_false(grepl("[0-9]{4}", paste(format(sm@value), collapse = " ")))   # no figures back to the model
      session$flushReact()
      expect_setequal(names(v$df()), c("doctor_id", "total"))
      bad <- tools$querychat_update_dashboard(query = "DELETE FROM visits", title = "x", table = "visits")
      expect_false(is.null(bad@error))
    })
    log <- brass_chat_history()
    expect_true("chef" %in% log$username)
    expect_true(all(log$clinic_id[log$username %in% "chef"] == 1))
  })
}

test_that("the model is told how to find today's date", {
  expect_match(BrassDB:::chat_date_instruction("sqlite"), "date\\('now'\\)")
  expect_match(BrassDB:::chat_date_instruction("postgres"), "CURRENT_DATE")
  expect_match(BrassDB:::chat_date_instruction("duckdb"), format(Sys.Date()), fixed = TRUE)
})

test_that("tools follow the privacy setting", {
  expect_equal(BrassDB:::chat_tools(NULL, TRUE), "update")
  expect_error(BrassDB:::chat_tools(c("update", "query"), TRUE), class = "brassdb_config")
  expect_true("query" %in% BrassDB:::chat_tools(NULL, FALSE))
})

test_that("the model setting defaults to Posit AI and can be changed", {
  withr::local_envvar(BRASSDB_CHAT_CLIENT = NA)
  withr::local_options(brassdb.chat_client = NULL)
  expect_equal(brass_chat_client(), "posit")
  withr::local_envvar(BRASSDB_CHAT_CLIENT = "anthropic/claude-sonnet-5-5")
  expect_equal(brass_chat_client(), "anthropic/claude-sonnet-5-5")
  expect_equal(brass_chat_client("ollama/llama3.1"), "ollama/llama3.1")
  p <- brass_chat_providers()
  expect_equal(p$setting[1], "posit")
  expect_false(p$data_leaves_site[p$provider == "Ollama (local model)"])
})

for (engine in test_engines()) {
  test_that(paste("the dictionary is drafted from the database on", engine), {
    skip_if_not_installed("yaml")
    chat_fixture(engine)
    if (engine == "postgres") brass_execute("COMMENT ON COLUMN visits.fee IS 'Fee in CFA francs'")
    f <- tempfile(fileext = ".yml")
    d <- brass_chat_dictionary(c("visits", "doctors"), file = f, glossary = c(consultation = "A row of visits"))
    expect_true(file.exists(f))
    expect_equal(d$relationships[[1]]$join, "visits.doctor_id = doctors.id")
    cols <- vapply(d$tables$visits$columns, `[[`, "", "name")
    expect_true(all(c("id", "fee", "patient") %in% cols))
    if (engine == "postgres") {
      fee <- d$tables$visits$columns[[which(cols == "fee")]]
      expect_equal(fee$description, "Fee in CFA francs")
    }
    back <- yaml::read_yaml(f)
    expect_equal(back$glossary$consultation, "A row of visits")
    # querychat takes the dictionary as a file or as the list itself
    skip_if_not_installed("querychat", "0.4.2")
    client <- ellmer::chat_openai(model = "gpt-4.1", credentials = function() "test-key-not-used")
    expect_s3_class(brass_chat(c("visits", "doctors"), client = client, data_dict = f), "QueryChat")
    expect_s3_class(brass_chat(c("visits", "doctors"), client = client, data_dict = d), "QueryChat")
  })
}

test_that("the greeting is written without the model, in French or English", {
  fr <- brass_chat_greeting(c("visits", "doctors"), language = "fr")
  expect_match(fr, "Tables disponibles : visits, doctors")
  expect_match(fr, "class=\"suggestion\"")
  en <- brass_chat_greeting("visits", language = "en", privacy = FALSE)
  expect_match(en, "How many rows")
  f <- tempfile(fileext = ".md")
  writeLines("Stored greeting", f)
  expect_equal(brass_chat_greeting("visits", file = f), "Stored greeting")
})

test_that("error messages lose quoted values under privacy", {
  m <- BrassDB:::chat_mask_message("ERROR:  invalid input syntax for type integer: \"Awa Sanou\"\nLINE 1: select\nDETAIL: Key (patient)=('Awa') exists.")
  expect_no_match(m, "Awa")
  expect_match(m, "invalid input syntax")
})

for (engine in test_engines()) {
  test_that(paste("hidden columns never reach the model or the screen on", engine), {
    skip_if_no_querychat()
    cfg <- chat_fixture(engine)
    role <- NULL
    if (engine == "postgres") {
      brass_clinic_scope("visits")
      role <- paste0("ask_", attr(cfg, "schema"))
      withr::defer({ pg_admin(sprintf("DROP OWNED BY %s", role)); pg_admin(sprintf("DROP ROLE IF EXISTS %s", role)) })
      brass_chat_setup(tables = c("visits", "doctors"), role = role)
    }
    spec <- brass_chat_source_spec(c("visits", "doctors"), role = role, hide_columns = list(visits = "patient"))
    src <- with_chat_context(brass_chat_source("visits", spec), clinic_id = 1)
    df <- with_chat_context(src$execute_query("SELECT * FROM visits"), clinic_id = 1)
    expect_false("patient" %in% names(df))
    expect_equal(nrow(df), 2)
    expect_error(with_chat_context(src$execute_query("SELECT patient FROM visits"), clinic_id = 1), class = "brassdb_chat_error")
    s <- with_chat_context(src$get_schema_result()$text, clinic_id = 1)
    expect_no_match(s, "patient")
    # the real table is untouched afterwards
    expect_true("patient" %in% names(brass_query("SELECT * FROM visits")))
  })
}

test_that("the assistant can run on DuckDB extracts", {
  skip_if_no_querychat()
  skip_if_not_installed("duckdb")
  chat_fixture("sqlite")
  brass_analytics_setup(tempfile("extracts"), tables = c("visits", "doctors"))
  withr::defer(BrassDB:::analytics_close())
  withr::defer(assign("analytics", NULL, envir = BrassDB:::.brass))
  brass_analytics_refresh()
  spec <- brass_chat_source_spec(c("visits", "doctors"), hide_columns = list(visits = "patient"))
  expect_equal(spec$engine, "duckdb")
  src <- brass_chat_source("visits", spec)
  expect_equal(src$get_db_type(), "DuckDB")
  df <- with_chat_context(src$execute_query("SELECT * FROM visits"), clinic_id = 2)
  expect_equal(nrow(df), 1)
  expect_false("patient" %in% names(df))
  expect_error(with_chat_context(src$execute_query("SELECT * FROM read_parquet('x.parquet')")), class = "brassdb_chat_refused")
})
