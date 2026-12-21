#' Ask the data: questions in plain language, answered with governed SQL
#'
#' `brass_chat()` gives a BrassDB platform an assistant built on the
#' 'querychat' package: a user types a question ("patients seen this week by
#' doctor"), a language model writes the SQL, BrassDB runs it, and the result
#' comes back as a reactive data frame that drives the platform's tables,
#' charts and downloads. Everything 'querychat' offers works on top of it
#' (the chat, `df()`, `sql()` and `title()`, several related tables, inline
#' charts), with BrassDB in charge of the database side:
#'
#' * **Read-only, three times over.** Every statement passes
#'   [brass_chat_check_sql()], then runs in a read-only transaction
#'   (PostgreSQL) or under `PRAGMA query_only` (SQLite), and on PostgreSQL
#'   under the role made by [brass_chat_setup()], which can only `SELECT` the
#'   tables you list.
#' * **Only the tables you list.** Every other table and view, and every
#'   `brass_*` table, is refused by name.
#' * **Clinic scoping.** On PostgreSQL row-level security applies to the
#'   generated SQL as to the app's own; on SQLite and on DuckDB extracts the
#'   tables are filtered on `clinic_id` before the statement runs.
#' * **Budgets.** Statements run on the `report` workload pool when there is
#'   one ([brass_workload_pools()]), with a statement timeout (PostgreSQL)
#'   and a row cap.
#' * **Privacy.** With `privacy = TRUE` (the default) the model is told the
#'   table structure and the question, never the rows: no value ranges or
#'   category lists in the schema (except those you declare in the data
#'   dictionary), no tool that sends results back, and errors stripped of
#'   quoted values. The rows go to the screen only.
#' * **A record.** Each statement is written to `brass_chat_log` (who, which
#'   clinic, the SQL, rows, time, outcome) and, when the platform has an audit
#'   table, to the audit log.
#'
#' In the server function call [brass_chat_server()] rather than
#' `qc$server()`, so the statements carry the signed-in user and clinic.
#'
#' @param tables Character vector of the tables (or views) the assistant may
#'   read. Required: there is no "all tables" default.
#' @param pool BrassDB pool name.
#' @param engine `"auto"` (DuckDB extracts when [brass_analytics_setup()] has
#'   an extract for every table, else the database), `"database"` or
#'   `"analytics"`.
#' @param client The model: `NULL` for [brass_chat_client()] (the platform's
#'   setting, by default Posit AI's free trial), a `"provider/model"` string or
#'   an 'ellmer' chat object.
#' @param greeting Markdown text or a file. `NULL` writes a greeting from the
#'   table names without calling the model ([brass_chat_greeting()]).
#' @param data_dict A data dictionary: a YAML file or a list, as written by
#'   [brass_chat_dictionary()].
#' @param data_description,extra_instructions,prompt_template Passed to
#'   'querychat'.
#' @param language `"fr"` or `"en"`: the language of the greeting written
#'   for you and of the assistant's answers. `NULL` leaves it to the model.
#' @param tools 'querychat' tools. Default: `"update"` (filter and sort the
#'   data) with privacy on; `c("update", "query", "visualize")` with privacy
#'   off ("visualize" only when 'ggsql' is installed). `"query"` and
#'   `"visualize"` send results (rows, or a picture of a chart) to the model,
#'   so they need `privacy = FALSE`.
#' @param privacy `TRUE` keeps every row away from the model (see above).
#' @param max_rows Most rows a statement returns; the rest are dropped and
#'   the result carries `attr(, "truncated") = TRUE`.
#' @param timeout_ms Statement timeout on PostgreSQL.
#' @param role PostgreSQL role the statements run under (`SET LOCAL ROLE`).
#'   Default: `BRASSDB_CHAT_ROLE`, then the role [brass_chat_setup()]
#'   recorded for this pool.
#' @param workload Workload pool used when it exists.
#' @param history Conversation history ('querychat'). `FALSE` by default:
#'   on a shared clinic computer the next user would otherwise see the
#'   previous user's conversation.
#' @param log,audit Write each statement to `brass_chat_log` / the audit
#'   table.
#' @param hide_columns Named list: for each table, columns the assistant
#'   must not see or return, such as `list(visits = "patient")`. The table is
#'   replaced, for the length of each statement, by a view without them
#'   (PostgreSQL: a temporary `security_invoker` view, so grants and
#'   row-level security still apply).
#' @param before_execute,after_execute Optional functions called with a list
#'   (`sql`, `kind`, `table`, `context`, and after execution `rows`, `ms`,
#'   `status`, `message`). `before_execute` may stop the statement by raising
#'   an error; BrassDB.enterprise uses these for permissions and limits.
#' @param clinic_id The clinic the statements are scoped to when no signed-in
#'   user's clinic is set by [brass_chat_server()]. Default: the pool's clinic.
#' @param id Module id ('querychat').
#' @param ... Further arguments for `querychat::QueryChat$new()`.
#' @return A `querychat::QueryChat` object. Use `$sidebar()`, `$ui()` or
#'   `$page()` in the UI (or [brass_chat_ui()]) and [brass_chat_server()] in
#'   the server.
#' @seealso `vignette("ask-your-data", package = "BrassDB")`
#' @export
#' @examples
#' if (requireNamespace("querychat", quietly = TRUE)) {
#'   brass_pool(brass_config("sqlite", path = tempfile(fileext = ".db")))
#'   brass_execute("CREATE TABLE visits (id INTEGER PRIMARY KEY, day TEXT, doctor TEXT, fee REAL)")
#'   brass_chat_setup()
#'   qc <- brass_chat("visits", client = "openai/gpt-4.1")
#'   qc$table_names()
#'   brass_close()
#' }
brass_chat <- function(tables, pool = "default", engine = c("auto", "database", "analytics"),
                       client = NULL, greeting = NULL, data_dict = NULL, data_description = NULL,
                       extra_instructions = NULL, prompt_template = NULL, language = NULL,
                       tools = NULL, privacy = TRUE, max_rows = 10000L, timeout_ms = 15000L,
                       role = NULL, workload = "report", history = FALSE, log = TRUE, audit = TRUE,
                       hide_columns = NULL, before_execute = NULL, after_execute = NULL, clinic_id = NULL,
                       id = NULL, ...) {
  chat_need()
  spec <- brass_chat_source_spec(tables, pool = pool, engine = engine, privacy = privacy, max_rows = max_rows,
                                 timeout_ms = timeout_ms, role = role, workload = workload, log = log, audit = audit,
                                 hide_columns = hide_columns, before_execute = before_execute, after_execute = after_execute,
                                 clinic_id = clinic_id)
  tools <- chat_tools(tools, privacy)
  dict <- chat_read_dict(data_dict)
  spec$dict <- dict
  instr <- c(
    if (!is.null(language)) chat_language_instruction(language),
    chat_date_instruction(spec$engine),
    if (isTRUE(privacy)) paste(
      "Privacy: you never see the rows of these tables, only their structure. Do not ask the user to paste data.",
      "Answer every question with the querychat_update_dashboard tool; the user sees its result on screen.",
      "That includes totals, counts, averages and other summaries: send the summary SELECT itself (with GROUP BY",
      "and aggregate functions, any columns you need) to querychat_update_dashboard. Here it does NOT need to return",
      "all the table's columns. You will not see the numbers: tell the user the answer is in the table on screen."),
    if (!is.null(extra_instructions)) chat_text_or_file(extra_instructions))
  if (is.null(greeting)) greeting <- brass_chat_greeting(tables, language = language %||% "en", privacy = privacy)
  else greeting <- chat_text_or_file(greeting)
  sources <- lapply(spec$tables, function(t) brass_chat_source(t, spec))
  args <- list(sources[[1]], spec$tables[[1]], greeting = greeting, history = history,
               client = client %||% brass_chat_client(), tools = tools,
               data_description = data_description, extra_instructions = if (length(instr)) paste(instr, collapse = "\n\n"),
               prompt_template = prompt_template, data_dict = chat_dict_file(data_dict, dict), id = id, ...)
  args <- args[!vapply(args, is.null, logical(1))]
  qc <- do.call(querychat::QueryChat$new, args)
  if (length(sources) > 1L) {
    for (i in seq_along(sources)[-1]) qc$add_table(sources[[i]], spec$tables[[i]], include_in_greeting = FALSE)
  }
  .brass$chat_specs[[qc$id]] <- spec
  qc
}

#' @rdname brass_chat
#' @param qc The object returned by [brass_chat()].
#' @param actor Who is asking: a user name or a list with `username` (and
#'   `user_id`). Default: [brass_actor()].
#' @param clinic_id The signed-in user's clinic. Default: the pool's clinic.
#' @param session The Shiny session.
#' @return `brass_chat_server()`: what `qc$server()` returns (`df()`,
#'   `sql()`, `title()`, `table()`, `client`).
#' @export
brass_chat_server <- function(qc, actor = NULL, clinic_id = NULL, ..., id = NULL, session = shiny::getDefaultReactiveDomain()) {
  chat_need()
  if (is.null(session)) brass_abort("brass_chat_server() must be called inside a Shiny server function.", class = "brassdb_chat")
  cx <- new.env(parent = emptyenv())
  cx$actor <- actor
  cx$clinic_id <- if (is.null(clinic_id)) NULL else check_clinic_id(clinic_id)
  cx$session <- substr(session$token %||% "", 1, 12)
  cx$question <- NA_character_
  session$userData$brass_chat_context <- cx
  # the question the user typed, for the log (shinychat's input id)
  id <- id %||% qc$id
  input_id <- paste0(id, "-chat_user_input")
  shiny::observeEvent(session$input[[input_id]], {
    q <- session$input[[input_id]]
    if (is.character(q) && length(q) == 1L) cx$question <- substr(q, 1, 2000)
  }, ignoreInit = TRUE)
  qc$server(..., id = id, session = session)
}

#' @rdname brass_chat
#' @param type `"sidebar"`, `"ui"` (a card) or `"page"`.
#' @param allow_attachments Let users attach files to their messages. `FALSE`
#'   by default: an attachment goes to the model whatever `privacy` says.
#' @return `brass_chat_ui()`: the UI.
#' @export
brass_chat_ui <- function(qc, type = c("sidebar", "ui", "page"), allow_attachments = FALSE, ...) {
  type <- match.arg(type)
  switch(type,
         sidebar = qc$sidebar(..., allow_attachments = allow_attachments),
         ui = qc$ui(..., allow_attachments = allow_attachments),
         page = qc$page(..., allow_attachments = allow_attachments))
}

#' The model behind the assistant
#'
#' Every platform names its model once, in its configuration, and
#' [brass_chat()] uses it. The default is Posit AI's free trial
#' (`ellmer::chat_posit()`): the first use opens a browser to sign in with a
#' Posit account and the token is then cached. The free trial is once per
#' account; after it Posit answers "402 Payment Required" until the account
#' has a Pro plan, and a paid provider or a local model is the alternative.
#' Paid providers and local models are a setting away; see
#' `brass_chat_providers()`.
#'
#' The setting is read, in order, from `client`, the option
#' `brassdb.chat_client` and the variable `BRASSDB_CHAT_CLIENT`
#' (for example `BRASSDB_CHAT_CLIENT=anthropic/claude-sonnet-5-5` in the
#' platform's `.Renviron`).
#'
#' @param client `"posit"`, a `"provider/model"` string, or an 'ellmer' chat
#'   object.
#' @return `brass_chat_client()`: the setting, as 'querychat' accepts it (a
#'   string, or the chat object).
#' @export
#' @examples
#' brass_chat_client()
#' brass_chat_client("anthropic/claude-sonnet-5-5")
#' brass_chat_providers()
brass_chat_client <- function(client = NULL) {
  client <- client %||% getOption("brassdb.chat_client") %||% Sys.getenv("BRASSDB_CHAT_CLIENT", "")
  if (inherits(client, "Chat") || inherits(client, "R6")) return(client)
  if (!is.character(client) || length(client) != 1L) brass_abort("`client` must be a string such as \"posit\" or \"anthropic/claude-sonnet-5-5\", or an ellmer chat object.", class = "brassdb_config")
  if (!nzchar(client)) client <- "posit"
  client
}

#' @rdname brass_chat_client
#' @return `brass_chat_providers()`: one row per supported provider, with the
#'   setting to use, whether it costs money, where the data goes and the
#'   credential it needs.
#' @export
brass_chat_providers <- function() {
  data.frame(
    setting = c("posit", "anthropic", "openai", "google_gemini",
                "azure_openai/<deployment>", "aws_bedrock/<model>", "ollama/<model>"),
    provider = c("Posit AI (free trial, then Posit Pro)", "Anthropic", "OpenAI", "Google Gemini",
                 "Azure OpenAI (private instance)", "AWS Bedrock (private instance)", "Ollama (local model)"),
    cost = c("free trial once per account, then paid", "paid", "paid", "paid", "paid", "paid", "free (own hardware)"),
    data_leaves_site = c(TRUE, TRUE, TRUE, TRUE, TRUE, TRUE, FALSE),
    credential = c("Posit account (browser sign-in, token cached)", "ANTHROPIC_API_KEY", "OPENAI_API_KEY",
                   "GEMINI_API_KEY", "AZURE_OPENAI_API_KEY + AZURE_OPENAI_ENDPOINT",
                   "AWS credentials", "none (OLLAMA server on the site)"),
    stringsAsFactors = FALSE)
}

#' Prepare a database for the assistant
#'
#' Creates `brass_chat_log`, the record of every statement the assistant
#' runs. On PostgreSQL, with `role`, it also creates a role without login
#' that can only `SELECT` `tables`, grants it to the app's login, and records
#' it for the pool, so [brass_chat()] runs every statement under it. Run it
#' from a migration, again whenever the list of tables changes.
#'
#' @param tables Tables the role may read (PostgreSQL, with `role`).
#' @param role Name of the role, such as `"<app>_ask"`. `NULL`: no role.
#' @param pool Pool name.
#' @return `TRUE`, invisibly.
#' @export
#' @examples
#' brass_pool(brass_config("sqlite", path = tempfile(fileext = ".db")))
#' brass_execute("CREATE TABLE visits (id INTEGER PRIMARY KEY, day TEXT)")
#' brass_chat_setup(tables = "visits")
#' brass_close()
brass_chat_setup <- function(tables = NULL, role = NULL, pool = "default") {
  ctx <- get_ctx(pool)
  ddl <- if (ctx$engine == "sqlite") {
    "CREATE TABLE IF NOT EXISTS brass_chat_log (
      id INTEGER PRIMARY KEY AUTOINCREMENT, at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%SZ','now')),
      username TEXT, clinic_id INTEGER, session TEXT, question TEXT, kind TEXT NOT NULL, table_name TEXT,
      sql_text TEXT NOT NULL, engine TEXT, rows_returned INTEGER, ms REAL, status TEXT NOT NULL, message TEXT)"
  } else {
    "CREATE TABLE IF NOT EXISTS brass_chat_log (
      id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY, at TIMESTAMPTZ NOT NULL DEFAULT now(),
      username TEXT, clinic_id INTEGER, session TEXT, question TEXT, kind TEXT NOT NULL, table_name TEXT,
      sql_text TEXT NOT NULL, engine TEXT, rows_returned INTEGER, ms DOUBLE PRECISION, status TEXT NOT NULL, message TEXT)"
  }
  brass_execute(ddl, pool = pool)
  brass_execute("CREATE INDEX IF NOT EXISTS idx_brass_chat_log_at ON brass_chat_log (at)", pool = pool)
  if (!is.null(role)) {
    if (ctx$engine != "postgres") brass_abort("A chat role needs PostgreSQL.", class = "brassdb_config")
    if (!grepl("^[a-z_][a-z0-9_]*$", role)) brass_abort("`role` must be a lower-case name.", class = "brassdb_config")
    tables <- tables %||% character()
    bad <- tables[!grepl("^[A-Za-z_][A-Za-z0-9_]*$", tables)]
    if (length(bad)) brass_abort(paste("Not plain table names:", paste(bad, collapse = ", ")), class = "brassdb_config")
    with_connection(ctx, function(con) {
      exists <- DBI::dbGetQuery(con, "SELECT 1 FROM pg_roles WHERE rolname = $1", params = list(role))
      if (!nrow(exists)) {
        can <- DBI::dbGetQuery(con, "SELECT rolcreaterole OR rolsuper AS c FROM pg_roles WHERE rolname = current_user")$c
        if (!isTRUE(can))
          brass_abort(sprintf("This login may not create the role %s. Ask the database administrator to run: CREATE ROLE %s NOLOGIN; GRANT %s TO <app login>;",
                              role, role, role), class = "brassdb_config")
        DBI::dbExecute(con, sprintf("CREATE ROLE %s NOLOGIN", dq(role)))
      }
      schema <- DBI::dbGetQuery(con, "SELECT current_schema() AS s")$s
      me <- DBI::dbGetQuery(con, "SELECT current_user AS u")$u
      DBI::dbExecute(con, sprintf("GRANT USAGE ON SCHEMA %s TO %s", dq(schema), dq(role)))
      DBI::dbExecute(con, sprintf("REVOKE ALL ON ALL TABLES IN SCHEMA %s FROM %s", dq(schema), dq(role)))
      for (t in tables) DBI::dbExecute(con, sprintf("GRANT SELECT ON %s TO %s", dq(t), dq(role)))
      member <- DBI::dbGetQuery(con, "SELECT pg_has_role(current_user, $1, 'MEMBER') AS m", params = list(role))$m
      # the login that runs the assistant must be a member; an owner login that
      # only sets things up need not be (the pack's roles script grants the app login)
      admin <- DBI::dbGetQuery(con, "SELECT pg_has_role(current_user, $1, 'MEMBER WITH ADMIN OPTION') OR
                                       (SELECT rolsuper FROM pg_roles WHERE rolname = current_user) AS a", params = list(role))$a
      if (!isTRUE(member) && isTRUE(admin)) DBI::dbExecute(con, sprintf("GRANT %s TO %s", dq(role), dq(me)))
    })
  }
  .brass$chat_roles[[pool]] <- role
  invisible(TRUE)
}

#' Is the assistant ready?
#'
#' Used by [brass_doctor()]. It does not call the model (that costs money and
#' needs the network); `brass_chat_ping()` does, once.
#'
#' @param pool Pool name.
#' @return `brass_chat_status()`: a list with `status` (`ok`, `warn`,
#'   `fail`), `detail`, `client`, `credential` (present or not), `role` and
#'   the last 24 hours' counts of statements by outcome.
#' @export
#' @examples
#' brass_pool(brass_config("sqlite", path = tempfile(fileext = ".db")))
#' brass_chat_status()
#' if (interactive()) brass_chat_ping()
#' brass_close()
brass_chat_status <- function(pool = "default") {
  client <- brass_chat_client()
  setting <- if (is.character(client)) client else class(client)[1]
  provider <- sub("/.*$", "", setting)
  cred <- switch(provider,
                 anthropic = nzchar(Sys.getenv("ANTHROPIC_API_KEY")),
                 openai = nzchar(Sys.getenv("OPENAI_API_KEY")),
                 google_gemini = , gemini = nzchar(Sys.getenv("GEMINI_API_KEY")) || nzchar(Sys.getenv("GOOGLE_API_KEY")),
                 azure_openai = nzchar(Sys.getenv("AZURE_OPENAI_API_KEY")),
                 NA)
  problems <- character()
  if (!requireNamespace("querychat", quietly = TRUE)) problems <- c(problems, "querychat is not installed")
  if (identical(cred, FALSE)) problems <- c(problems, sprintf("no API key for %s", provider))
  ctx <- get_ctx(pool)
  roles <- unique(unlist(lapply(.brass$chat_specs, function(s) s$role)))
  if (ctx$engine == "postgres" && !length(roles)) problems <- c(problems, "statements run under the app login, not a read-only role (brass_chat_setup(role = ))")
  counts <- tryCatch(brass_query(
    "SELECT status, COUNT(*) AS n FROM brass_chat_log WHERE at >= ? GROUP BY status",
    list(if (ctx$engine == "sqlite") format(Sys.time() - 86400, "%Y-%m-%dT%H:%M:%SZ", tz = "UTC") else Sys.time() - 86400), pool = pool),
    error = function(e) NULL)
  if (is.null(counts)) problems <- c(problems, "no brass_chat_log table (brass_chat_setup())")
  n <- function(s) if (is.null(counts)) 0 else sum(counts$n[counts$status == s])
  errors <- n("error"); total <- n("ok") + n("refused") + errors
  if (total >= 20 && errors / total > 0.2) problems <- c(problems, sprintf("%d of %d statements failed in 24 h", errors, total))
  status <- if (!requireNamespace("querychat", quietly = TRUE) || is.null(counts)) "fail" else if (length(problems)) "warn" else "ok"
  detail <- sprintf("model %s%s; %d statements in 24 h (%d refused, %d failed)%s", setting,
                    if (identical(provider, "posit")) " (Posit AI free trial: sign in once in a browser)" else "",
                    total, n("refused"), errors, if (length(problems)) paste0("; ", paste(problems, collapse = "; ")) else "")
  list(status = status, detail = detail, client = setting, credential = cred, role = roles,
       ok = n("ok"), refused = n("refused"), errors = errors)
}

#' @rdname brass_chat_status
#' @param client The model setting, as for [brass_chat_client()].
#' @return `brass_chat_ping()`: `TRUE` when the model answered, with the
#'   reply time in `attr(, "ms")`; otherwise `FALSE` with the error in
#'   `attr(, "error")`.
#' @export
brass_chat_ping <- function(client = NULL) {
  chat_need()
  client <- brass_chat_client(client)
  t0 <- Sys.time()
  r <- tryCatch({
    ch <- if (is.character(client)) ellmer::chat(client, echo = "none") else client$clone()
    ch$chat("Reply with the single word: ready", echo = "none")
  }, error = function(e) e)
  ms <- as.numeric(difftime(Sys.time(), t0, units = "secs")) * 1000
  if (inherits(r, "error")) return(structure(FALSE, error = conditionMessage(r), ms = ms))
  structure(TRUE, ms = ms, reply = as.character(r))
}

#' The record of what the assistant ran
#'
#' @param since Only statements at or after this time (`POSIXct` or text).
#' @param username Only this user's statements.
#' @param status `"ok"`, `"refused"` or `"error"`.
#' @param limit Most rows, newest first.
#' @param pool Pool name.
#' @return A data frame from `brass_chat_log`.
#' @export
#' @examples
#' brass_pool(brass_config("sqlite", path = tempfile(fileext = ".db")))
#' brass_chat_setup()
#' brass_chat_history()
#' brass_close()
brass_chat_history <- function(since = NULL, username = NULL, status = NULL, limit = 500L, pool = "default") {
  where <- character()
  params <- list()
  if (!is.null(since)) {
    where <- c(where, "at >= ?")
    params <- c(params, list(if (inherits(since, "POSIXt")) format(since, "%Y-%m-%dT%H:%M:%SZ", tz = "UTC") else as.character(since)))
  }
  if (!is.null(username)) { where <- c(where, "username = ?"); params <- c(params, list(username)) }
  if (!is.null(status)) { where <- c(where, "status = ?"); params <- c(params, list(status)) }
  sql <- paste0("SELECT * FROM brass_chat_log", if (length(where)) paste(" WHERE", paste(where, collapse = " AND ")),
                " ORDER BY id DESC LIMIT ", as.integer(limit))
  brass_query(sql, params, pool = pool)
}

# ---- the data source ----

#' The governed data source behind brass_chat()
#'
#' `brass_chat_source_spec()` collects the rules (pool, engine, tables,
#' privacy, limits, role, hooks) and `brass_chat_source()` returns a
#' 'querychat' `DataSource` for one table under those rules. [brass_chat()]
#' calls both; use them directly to add a BrassDB table to a `QueryChat`
#' object you build yourself (`qc$add_table(brass_chat_source("visits",
#' spec), "visits")`).
#'
#' @inheritParams brass_chat
#' @param table One of `spec$tables`.
#' @param spec The object returned by `brass_chat_source_spec()`.
#' @return `brass_chat_source_spec()`: an environment of settings.
#'   `brass_chat_source()`: an R6 object inheriting from
#'   `querychat::DataSource`.
#' @export
#' @examples
#' brass_pool(brass_config("sqlite", path = tempfile(fileext = ".db")))
#' brass_execute("CREATE TABLE visits (id INTEGER PRIMARY KEY, day TEXT, fee REAL)")
#' spec <- brass_chat_source_spec("visits", hide_columns = list(visits = "fee"))
#' spec$tables
#' if (requireNamespace("querychat", quietly = TRUE)) {
#'   src <- brass_chat_source("visits", spec)
#' }
#' brass_close()
brass_chat_source_spec <- function(tables, pool = "default", engine = c("auto", "database", "analytics"),
                                   privacy = TRUE, max_rows = 10000L, timeout_ms = 15000L, role = NULL,
                                   workload = "report", log = TRUE, audit = TRUE, hide_columns = NULL,
                                   before_execute = NULL, after_execute = NULL, clinic_id = NULL) {
  engine <- match.arg(engine)
  if (missing(tables) || !is.character(tables) || !length(tables) || anyNA(tables))
    brass_abort("Name the tables the assistant may read in `tables`.", class = "brassdb_config")
  bad <- tables[!grepl("^[A-Za-z_][A-Za-z0-9_]*$", tables) | grepl("^brass_", tables)]
  if (length(bad)) brass_abort(paste("Not available to the assistant:", paste(bad, collapse = ", ")), class = "brassdb_config")
  ctx <- get_ctx(pool)
  a <- .brass$analytics
  have_extracts <- !is.null(a) && requireNamespace("duckdb", quietly = TRUE) && all(tables %in% analytics_tables_present(a))
  if (engine == "analytics" && !have_extracts)
    brass_abort("engine = \"analytics\" needs a DuckDB extract of every table (brass_analytics_setup(), brass_analytics_refresh()).", class = "brassdb_config")
  run_engine <- if (engine == "analytics" || (engine == "auto" && have_extracts)) "duckdb" else ctx$engine
  spec <- new.env(parent = emptyenv())
  spec$tables <- unique(tables)
  spec$pool <- pool
  spec$engine <- run_engine
  spec$db_engine <- ctx$engine
  spec$privacy <- isTRUE(privacy)
  spec$max_rows <- as.integer(max_rows)
  spec$timeout_ms <- as.integer(timeout_ms)
  spec$role <- role %||% (if (nzchar(Sys.getenv("BRASSDB_CHAT_ROLE"))) Sys.getenv("BRASSDB_CHAT_ROLE")) %||% .brass$chat_roles[[pool]]
  if (!is.null(spec$role) && ctx$engine != "postgres") spec$role <- NULL
  spec$workload <- workload
  spec$log <- isTRUE(log)
  spec$audit <- isTRUE(audit)
  spec$before_execute <- before_execute
  spec$clinic_id <- if (is.null(clinic_id)) NULL else check_clinic_id(clinic_id)
  spec$after_execute <- after_execute
  spec$hidden <- NULL
  spec$hidden_at <- 0
  hide <- hide_columns %||% list()
  if (length(hide) && (is.null(names(hide)) || !all(names(hide) %in% spec$tables)))
    brass_abort("`hide_columns` must be a list named by tables of the assistant.", class = "brassdb_config")
  for (h in hide) if (!is.character(h) || any(!grepl("^[A-Za-z_][A-Za-z0-9_]*$", h)))
    brass_abort("`hide_columns` must name plain columns.", class = "brassdb_config")
  spec$hide <- hide[vapply(hide, length, 1L) > 0]
  spec$dict <- NULL
  if (run_engine != "duckdb") {
    missing_tabs <- setdiff(tolower(spec$tables), tolower(chat_relations(spec)))
    if (length(missing_tabs)) brass_abort(paste("No such table or view:", paste(missing_tabs, collapse = ", ")), class = "brassdb_config")
  }
  spec
}

#' @rdname brass_chat_source_spec
#' @export
brass_chat_source <- function(table, spec) {
  chat_need()
  if (!table %in% spec$tables) brass_abort(paste("Not in this assistant's tables:", table), class = "brassdb_config")
  cls <- chat_source_class()
  cls$new(table, spec)
}

chat_source_class <- function() {
  if (!is.null(.brass$chat_class)) return(.brass$chat_class)
  cls <- R6::R6Class("BrassChatSource", inherit = querychat::DataSource,
    public = list(
      table_name = NULL,
      spec = NULL,
      initialize = function(table_name, spec) {
        self$table_name <- table_name
        self$spec <- spec
        private$colnames <- names(chat_run(spec, sprintf("SELECT * FROM %s WHERE 1 = 0", dq(table_name)),
                                           kind = "columns", table = table_name, log = FALSE, check = FALSE))
      },
      get_db_type = function() switch(self$spec$engine, postgres = "PostgreSQL", sqlite = "SQLite", duckdb = "DuckDB"),
      get_schema = function(categorical_threshold = 20, table_spec = NULL) {
        self$get_schema_result(categorical_threshold, table_spec)$text
      },
      get_schema_result = function(categorical_threshold = 20, table_spec = NULL) {
        chat_schema(self$spec, self$table_name, categorical_threshold, table_spec)
      },
      execute_query = function(query) {
        if (is.null(query) || !nzchar(trimws(query))) {
          query <- sprintf("SELECT * FROM %s", dq(self$table_name))
          return(chat_run(self$spec, query, kind = "data", table = self$table_name, check = FALSE))
        }
        chat_run(self$spec, query, kind = "query", table = self$table_name)
      },
      test_query = function(query, require_all_columns = FALSE) {
        df <- chat_run(self$spec, query, kind = "filter", table = self$table_name, n = 1L)
        # with privacy the update tool is the only one, so it also carries
        # summaries (GROUP BY, totals): the result goes to the screen, never
        # to the model, so it need not keep the table's columns
        if (isTRUE(require_all_columns) && !isTRUE(self$spec$privacy)) {
          miss <- setdiff(private$colnames, names(df))
          if (length(miss)) {
            brass_abort(sprintf("Query result missing required columns: %s. The query must return all original table columns (in any order).",
                                paste0("'", miss, "'", collapse = ", ")),
                        class = c("querychat_missing_columns_error", "brassdb_chat"))
          }
        }
        df
      },
      get_data = function() self$execute_query(NULL),
      get_data_description = function() {
        d <- self$spec$dict$tables[[self$table_name]]$description
        if (is.null(d)) "" else d
      },
      cleanup = function() invisible(NULL)
    ))
  .brass$chat_class <- cls
  cls
}

# Run one statement under the assistant's rules; log it; return a data frame.
chat_run <- function(spec, sql, kind, table = NA_character_, n = NULL, log = TRUE, check = TRUE) {
  cx <- chat_context(spec)
  t0 <- Sys.time()
  status <- "ok"
  msg <- NA_character_
  rows <- NA_integer_
  info <- list(sql = sql, kind = kind, table = table, context = cx)
  res <- tryCatch({
    if (isTRUE(check)) sql <- brass_chat_check_sql(sql, allowed = spec$tables, hidden = chat_hidden(spec), engine = spec$engine,
                                             schemas = chat_schemas(spec))
    if (is.function(spec$before_execute) && kind != "columns") spec$before_execute(info)
    limit <- n %||% spec$max_rows
    df <- chat_with_con(spec, cx$clinic_id, function(con) {
      r <- DBI::dbSendQuery(con, sql)
      on.exit(DBI::dbClearResult(r), add = TRUE)
      DBI::dbFetch(r, n = limit + 1L)
    })
    if (nrow(df) > limit) {
      df <- df[seq_len(limit), , drop = FALSE]
      attr(df, "truncated") <- TRUE
    }
    rows <- nrow(df)
    df
  }, error = function(e) e)
  if (inherits(res, "error")) {
    status <- if (inherits(res, "brassdb_chat_refused")) "refused" else "error"
    msg <- conditionMessage(res)
    if (!inherits(res, "brassdb_chat") && spec$privacy) msg <- chat_mask_message(msg)
  }
  ms <- as.numeric(difftime(Sys.time(), t0, units = "secs")) * 1000
  if (isTRUE(log) && spec$log && kind != "columns") chat_log(spec, cx, kind, table, sql, rows, ms, status, msg)
  if (is.function(spec$after_execute) && kind != "columns") {
    try(spec$after_execute(c(info, list(rows = rows, ms = ms, status = status, message = msg))), silent = TRUE)
  }
  if (inherits(res, "error")) {
    if (inherits(res, "brassdb_chat")) stop(res)
    brass_abort(msg, class = c("brassdb_chat_error", "brassdb_chat"))
  }
  res
}

# Check a connection out of the right pool and make it read-only and scoped
# for the length of f(con).
chat_with_con <- function(spec, clinic, f) {
  if (spec$engine == "duckdb") {
    a <- analytics_settings()
    clinic <- clinic %||% tryCatch(brass_clinic_id(spec$pool), error = function(e) NA_integer_)
    # its own reader, with file access shut off except to the extracts
    con <- analytics_reader(a, if (is.null(clinic)) NA_integer_ else clinic, locked = TRUE)
    if (!length(spec$hide)) return(f(con))
    DBI::dbExecute(con, "CREATE SCHEMA IF NOT EXISTS brass_ask")
    on.exit({
      try(DBI::dbExecute(con, "SET search_path = 'main'"), silent = TRUE)
      for (t in names(spec$hide)) try(DBI::dbExecute(con, sprintf("DROP VIEW IF EXISTS brass_ask.%s", dq(t))), silent = TRUE)
    }, add = TRUE)
    for (t in names(spec$hide))
      DBI::dbExecute(con, sprintf("CREATE OR REPLACE VIEW brass_ask.%s AS SELECT * EXCLUDE (%s) FROM main.%s",
                                  dq(t), paste(dq(spec$hide[[t]]), collapse = ", "), dq(t)))
    DBI::dbExecute(con, "SET search_path = 'brass_ask,main'")
    return(f(con))
  }
  go <- function() {
    ctx <- get_ctx(spec$pool)
    con <- checkout(ctx)
    on.exit(pool_return(ctx, con), add = TRUE)
    if (ctx$engine == "postgres") {
      DBI::dbExecute(con, "BEGIN")
      on.exit(try(DBI::dbExecute(con, "ROLLBACK"), silent = TRUE), add = TRUE, after = FALSE)
      # hidden columns: temporary views (dropped by the rollback) that shadow the tables
      for (t in names(spec$hide)) {
        keep <- setdiff(chat_columns(con, t, "postgres"), spec$hide[[t]])
        DBI::dbExecute(con, sprintf("CREATE TEMP VIEW %s WITH (security_invoker = true) AS SELECT %s FROM %s.%s",
                                    dq(t), paste(dq(keep), collapse = ", "), dq(chat_schema_of(con, t)), dq(t)))
        if (!is.null(spec$role)) DBI::dbExecute(con, sprintf("GRANT SELECT ON pg_temp.%s TO %s", dq(t), dq(spec$role)))
      }
      DBI::dbExecute(con, "SET TRANSACTION READ ONLY")
      DBI::dbExecute(con, sprintf("SET LOCAL statement_timeout = %d", spec$timeout_ms))
      # strings end where the checks think they end
      DBI::dbExecute(con, "SET LOCAL standard_conforming_strings = on")
      if (!is.null(spec$role)) DBI::dbExecute(con, paste("SET LOCAL ROLE", dq(spec$role)))
      if (!is.null(clinic)) set_clinic_setting(con, clinic, local = TRUE)
      return(f(con))
    }
    # SQLite: shadow scoped tables with filtered temporary views, then forbid writes
    clinic <- clinic %||% ctx$config$clinic_id
    made <- character()
    on.exit({
      try(DBI::dbExecute(con, "PRAGMA query_only = 0"), silent = TRUE)
      for (v in made) try(DBI::dbExecute(con, sprintf("DROP VIEW IF EXISTS temp.%s", dq(v))), silent = TRUE)
    }, add = TRUE, after = FALSE)
    scoped <- !is.null(clinic) && !is.na(clinic)
    for (t in spec$tables) {
      cols <- DBI::dbListFields(con, t)
      filter <- scoped && "clinic_id" %in% cols
      hide <- spec$hide[[t]]
      if (!filter && !length(hide)) next
      DBI::dbExecute(con, sprintf("CREATE TEMP VIEW %s AS SELECT %s FROM main.%s%s", dq(t),
                                  if (length(hide)) paste(dq(setdiff(cols, hide)), collapse = ", ") else "*", dq(t),
                                  if (filter) sprintf(" WHERE clinic_id = %d", as.integer(clinic)) else ""))
      made <- c(made, t)
    }
    DBI::dbExecute(con, "PRAGMA query_only = 1")
    f(con)
  }
  wl <- spec$workload
  if (!is.null(wl) && !is.null(.brass$pools[[paste0(spec$pool, "@", wl)]])) brass_with_workload(wl, go) else go()
}

chat_columns <- function(con, table, engine) {
  if (engine == "postgres") {
    return(DBI::dbGetQuery(con, "SELECT a.attname AS name FROM pg_attribute a WHERE a.attrelid = to_regclass($1) AND a.attnum > 0 AND NOT a.attisdropped ORDER BY a.attnum",
                           params = list(dq(table)))$name)
  }
  DBI::dbListFields(con, table)
}

chat_schema_of <- function(con, table) {
  DBI::dbGetQuery(con, "SELECT n.nspname AS s FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace WHERE c.oid = to_regclass($1)",
                  params = list(dq(table)))$s
}

# Every table and view the database has (current schema / main / extracts)
chat_relations <- function(spec) {
  if (spec$engine == "duckdb") return(names(.brass$analytics$tables))
  ctx <- get_ctx(spec$pool)
  with_connection(ctx, function(con) {
    if (ctx$engine == "postgres") {
      DBI::dbGetQuery(con, "SELECT c.relname AS name FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace
                            WHERE c.relkind IN ('r','v','m','p','f') AND n.nspname = ANY (current_schemas(false))")$name
    } else {
      DBI::dbGetQuery(con, "SELECT name FROM sqlite_master WHERE type IN ('table','view')")$name
    }
  })
}

chat_hidden <- function(spec) {
  now <- as.numeric(Sys.time())
  if (is.null(spec$hidden) || now - spec$hidden_at > 300) {
    spec$hidden <- setdiff(tolower(chat_relations(spec)), tolower(spec$tables))
    spec$hidden_at <- now
  }
  spec$hidden
}

# Schemas and databases of the assistant's connection: a table named with one
# of them in front is refused (it would reach past the filtered views).
chat_schemas <- function(spec) {
  now <- as.numeric(Sys.time())
  if (!is.null(spec$schemas) && now - (spec$schemas_at %||% 0) <= 300) return(spec$schemas)
  s <- tryCatch(switch(spec$engine,
    postgres = brass_with_connection(function(con) c(DBI::dbGetQuery(con, "SELECT nspname AS s FROM pg_namespace")$s,
                                                      DBI::dbGetQuery(con, "SELECT current_database() AS s")$s), pool = spec$pool),
    sqlite = brass_with_connection(function(con) DBI::dbGetQuery(con, "PRAGMA database_list")$name, pool = spec$pool),
    duckdb = character()), error = function(e) character())
  spec$schemas <- unique(tolower(s))
  spec$schemas_at <- now
  spec$schemas
}

# Per-session context set by brass_chat_server(), else the process's actor.
chat_context <- function(spec = NULL) {
  s <- if (requireNamespace("shiny", quietly = TRUE)) shiny::getDefaultReactiveDomain() else NULL
  cx <- if (!is.null(s)) tryCatch(s$userData$brass_chat_context, error = function(e) NULL) else NULL
  actor <- if (!is.null(cx)) cx$actor else NULL
  actor <- actor %||% brass_actor()
  if (is.character(actor)) actor <- list(username = actor)
  list(username = actor$username %||% NA_character_, user_id = actor$user_id %||% NA_integer_,
       clinic_id = (if (!is.null(cx)) cx$clinic_id) %||% (if (!is.null(spec)) spec$clinic_id),
       session = if (!is.null(cx)) cx$session else NA_character_,
       question = if (!is.null(cx)) cx$question else NA_character_)
}

chat_log <- function(spec, cx, kind, table, sql, rows, ms, status, msg) {
  try({
    ctx <- get_ctx(spec$pool)
    clinic <- cx$clinic_id %||% ctx$config$clinic_id %||% NA_integer_
    vals <- list(as_scalar(cx$username, NA_character_), as.integer(clinic), as_scalar(cx$session, NA_character_),
                 as_scalar(cx$question, NA_character_), kind, as_scalar(table, NA_character_), sql, spec$engine,
                 as.integer(rows), round(ms, 2), status, as_scalar(msg, NA_character_))
    run_statement(ctx, "INSERT INTO brass_chat_log (username, clinic_id, session, question, kind, table_name, sql_text, engine, rows_returned, ms, status, message) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)",
                  vals, DBI::dbExecute, "chat log")
    if (spec$audit && kind %in% c("query", "filter") && chat_has_audit(ctx)) {
      brass_with_actor(list(username = cx$username %||% NA_character_, user_id = cx$user_id), function()
        brass_audit(paste0("ask.", kind), "assistant", record_type = as_scalar(table, NA_character_),
                    new_value = sql, success = identical(status, "ok"), pool = spec$pool))
    }
  }, silent = TRUE)
  invisible()
}

chat_has_audit <- function(ctx) {
  key <- paste0("chat_audit_", ctx$name)
  if (is.null(.brass[[key]])) {
    tbl <- ctx$config$audit_table %||% "audit_log"
    .brass[[key]] <- isTRUE(tryCatch(with_connection(ctx, function(con) DBI::dbExistsTable(con, tbl)), error = function(e) FALSE))
  }
  .brass[[key]]
}

# Schema for the model: querychat's own builder on a governed connection;
# with privacy, no values that are not declared in the data dictionary.
chat_schema <- function(spec, table, threshold, table_spec) {
  table_spec <- table_spec %||% spec$dict$tables[[table]]
  details <- chat_with_con(spec, chat_context(spec)$clinic_id, function(con) {
    if (spec$privacy) {
      # column names and types only: one empty row, no statistics
      sample <- DBI::dbGetQuery(con, sprintf("SELECT * FROM %s WHERE 1 = 0", dq(table)))
      cols <- names(sample)
      documented <- list()
      for (s in table_spec$columns %||% list()) documented[[s$name]] <- s
      lapply(cols, function(col) {
        s <- documented[[col]]
        cls <- class(sample[[col]])[1]
        list(name = col, sql_type = s$type %||% chat_r_type(cls), units = s$units %||% NA_character_,
             description = s$description %||% NA_character_,
             min_val = if (!is.null(s$range)) as.character(s$range$min %||% "?") else NA_character_,
             max_val = if (!is.null(s$range)) as.character(s$range$max %||% "?") else NA_character_,
             categories = if (!is.null(s$values)) as.list(as.character(s$values)) else list(),
             constraints = if (length(s$constraints)) as.list(s$constraints) else list())
      })
    } else {
      querychat::DBISource$new(con, table)$get_schema_result(threshold, table_spec = table_spec)$columns
    }
  })
  list(text = chat_schema_text(dq(table), details), columns = details)
}

chat_schema_text <- function(display, details) {
  out <- c(paste("Table:", display), "Columns:")
  for (col in details) {
    line <- paste0("- ", col$name, " (", col$sql_type, ")")
    if (!is.na(col$units)) line <- paste0(line, " [", col$units, "]")
    if (!is.na(col$description)) line <- paste(line, paste0("  Description: ", col$description), sep = "\n")
    if (length(col$constraints)) line <- paste(line, paste0("  Constraints: ", paste(col$constraints, collapse = ", ")), sep = "\n")
    if (!is.na(col$min_val) && !is.na(col$max_val)) {
      line <- paste(line, paste0("  Range: ", col$min_val, " to ", col$max_val), sep = "\n")
    } else if (length(col$categories)) {
      line <- paste(line, paste0("  Categorical values: ", paste0("'", col$categories, "'", collapse = ", ")), sep = "\n")
    }
    out <- c(out, line)
  }
  paste(out, collapse = "\n")
}

chat_r_type <- function(cls) {
  switch(cls, integer = "INTEGER", integer64 = "INTEGER", numeric = "FLOAT", double = "FLOAT", logical = "BOOLEAN",
         Date = "DATE", POSIXct = "TIMESTAMP", POSIXt = "TIMESTAMP", "TEXT")
}

# Engine messages can quote the values that failed ("invalid input syntax for
# type integer: \"Kaboré\""): keep the message, drop the values.
chat_mask_message <- function(msg) {
  msg <- strsplit(msg, "\n", fixed = TRUE)[[1]]
  msg <- msg[!grepl("^\\s*(DETAIL|HINT|CONTEXT|LINE [0-9]+|\\^)", msg)]
  msg <- gsub("\"[^\"]*\"", "\"...\"", gsub("'[^']*'", "'...'", paste(msg, collapse = " ")))
  trimws(msg)
}

chat_tools <- function(tools, privacy) {
  has_viz <- requireNamespace("ggsql", quietly = TRUE) && utils::packageVersion("ggsql") >= "0.5.2"
  if (is.null(tools)) {
    tools <- if (isTRUE(privacy)) "update" else c("update", "query", if (has_viz) "visualize")
  }
  tools <- unique(sub("^filter$", "update", tools))
  if (isTRUE(privacy) && any(c("query", "visualize") %in% tools)) {
    brass_abort("The \"query\" and \"visualize\" tools send results to the model; they need privacy = FALSE.", class = "brassdb_config")
  }
  tools
}

chat_language_instruction <- function(language) {
  switch(match.arg(language, c("fr", "en")),
         fr = "Always answer in French, whatever the language of the table and column names. Write titles in French.",
         en = "Always answer in English.")
}

chat_text_or_file <- function(x) {
  if (is.character(x) && length(x) == 1L && !grepl("\n", x, fixed = TRUE) && file.exists(x))
    return(paste(readLines(x, warn = FALSE, encoding = "UTF-8"), collapse = "\n"))
  paste(x, collapse = "\n")
}

chat_read_dict <- function(x) {
  if (is.null(x)) return(NULL)
  if (is.character(x)) {
    if (!requireNamespace("yaml", quietly = TRUE)) brass_abort("Reading a data dictionary needs the yaml package.", class = "brassdb_config")
    x <- yaml::read_yaml(x)
  }
  if (!is.list(x) || is.null(x$tables)) brass_abort("A data dictionary needs a `tables` section.", class = "brassdb_config")
  x
}

# querychat reads a dictionary only from a YAML file: write a list to one.
chat_dict_file <- function(given, dict) {
  if (is.null(dict)) return(NULL)
  if (is.character(given) && length(given) == 1L && file.exists(given)) return(given)
  f <- tempfile("brass_dict_", fileext = ".yml")
  if (is.null(dict$name)) dict$name <- "data"
  yaml::write_yaml(dict, f)
  f
}

# Models do not know today's date: they guessed "2023-04" for "this month".
chat_date_instruction <- function(engine) {
  today <- switch(engine, sqlite = "date('now')", "CURRENT_DATE")
  month <- switch(engine, sqlite = "strftime('%Y-%m', 'now')", postgres = "to_char(CURRENT_DATE, 'YYYY-MM')",
                  "strftime(current_date, '%Y-%m')")
  paste0("Dates: never guess the year or the month. For today, this month or this year use the database's own date, ",
         today, " (this month as text 'YYYY-MM': ", month, "). Date columns stored as text are 'YYYY-MM-DD'. ",
         "When this assistant was started the date was ", format(Sys.Date()), ".")
}

chat_need <- function() {
  for (p in c("querychat", "R6")) {
    if (!requireNamespace(p, quietly = TRUE))
      brass_abort(sprintf("The assistant needs the %s package: install.packages(\"querychat\").", p), class = "brassdb_chat")
  }
  if (utils::packageVersion("querychat") < "0.4.2")
    brass_abort("The assistant needs querychat 0.4.2 or later.", class = "brassdb_chat")
  # shinychat 0.5 fails to load with an older S7 ("Can't find property <S7_generic>@dispatch_args")
  if (requireNamespace("S7", quietly = TRUE) && utils::packageVersion("S7") < "1.0.0")
    brass_abort("The assistant needs S7 1.0.0 or later (shinychat does): install.packages(\"S7\").", class = "brassdb_chat")
}

# R6 method bodies of BrassChatSource refer to these
utils::globalVariables(c("self", "private"))
