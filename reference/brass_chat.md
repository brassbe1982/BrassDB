# Ask the data: questions in plain language, answered with governed SQL

`brass_chat()` gives a BrassDB platform an assistant built on the
'querychat' package: a user types a question ("patients seen this week
by doctor"), a language model writes the SQL, BrassDB runs it, and the
result comes back as a reactive data frame that drives the platform's
tables, charts and downloads. Everything 'querychat' offers works on top
of it (the chat, [`df()`](https://rdrr.io/r/stats/Fdist.html), `sql()`
and [`title()`](https://rdrr.io/r/graphics/title.html), several related
tables, inline charts), with BrassDB in charge of the database side:

## Usage

``` r
brass_chat(
  tables,
  pool = "default",
  engine = c("auto", "database", "analytics"),
  client = NULL,
  greeting = NULL,
  data_dict = NULL,
  data_description = NULL,
  extra_instructions = NULL,
  prompt_template = NULL,
  language = NULL,
  tools = NULL,
  privacy = TRUE,
  max_rows = 10000L,
  timeout_ms = 15000L,
  role = NULL,
  workload = "report",
  history = FALSE,
  log = TRUE,
  audit = TRUE,
  hide_columns = NULL,
  before_execute = NULL,
  after_execute = NULL,
  clinic_id = NULL,
  id = NULL,
  ...
)

brass_chat_server(
  qc,
  actor = NULL,
  clinic_id = NULL,
  ...,
  id = NULL,
  session = shiny::getDefaultReactiveDomain()
)

brass_chat_ui(
  qc,
  type = c("sidebar", "ui", "page"),
  allow_attachments = FALSE,
  ...
)
```

## Arguments

- tables:

  Character vector of the tables (or views) the assistant may read.
  Required: there is no "all tables" default.

- pool:

  BrassDB pool name.

- engine:

  `"auto"` (DuckDB extracts when
  [`brass_analytics_setup()`](https://brassbe1982.github.io/BrassDB/reference/brass_analytics_setup.md)
  has an extract for every table, else the database), `"database"` or
  `"analytics"`.

- client:

  The model: `NULL` for
  [`brass_chat_client()`](https://brassbe1982.github.io/BrassDB/reference/brass_chat_client.md)
  (the platform's setting, by default Posit AI's free trial), a
  `"provider/model"` string or an 'ellmer' chat object.

- greeting:

  Markdown text or a file. `NULL` writes a greeting from the table names
  without calling the model
  ([`brass_chat_greeting()`](https://brassbe1982.github.io/BrassDB/reference/brass_chat_greeting.md)).

- data_dict:

  A data dictionary: a YAML file or a list, as written by
  [`brass_chat_dictionary()`](https://brassbe1982.github.io/BrassDB/reference/brass_chat_dictionary.md).

- data_description, extra_instructions, prompt_template:

  Passed to 'querychat'.

- language:

  `"fr"` or `"en"`: the language of the greeting written for you and of
  the assistant's answers. `NULL` leaves it to the model.

- tools:

  'querychat' tools. Default: `"update"` (filter and sort the data) with
  privacy on; `c("update", "query", "visualize")` with privacy off
  ("visualize" only when 'ggsql' is installed). `"query"` and
  `"visualize"` send results (rows, or a picture of a chart) to the
  model, so they need `privacy = FALSE`.

- privacy:

  `TRUE` keeps every row away from the model (see above).

- max_rows:

  Most rows a statement returns; the rest are dropped and the result
  carries `attr(, "truncated") = TRUE`.

- timeout_ms:

  Statement timeout on PostgreSQL.

- role:

  PostgreSQL role the statements run under (`SET LOCAL ROLE`). Default:
  `BRASSDB_CHAT_ROLE`, then the role
  [`brass_chat_setup()`](https://brassbe1982.github.io/BrassDB/reference/brass_chat_setup.md)
  recorded for this pool.

- workload:

  Workload pool used when it exists.

- history:

  Conversation history ('querychat'). `FALSE` by default: on a shared
  clinic computer the next user would otherwise see the previous user's
  conversation.

- log, audit:

  Write each statement to `brass_chat_log` / the audit table.

- hide_columns:

  Named list: for each table, columns the assistant must not see or
  return, such as `list(visits = "patient")`. The table is replaced, for
  the length of each statement, by a view without them (PostgreSQL: a
  temporary `security_invoker` view, so grants and row-level security
  still apply).

- before_execute, after_execute:

  Optional functions called with a list (`sql`, `kind`, `table`,
  `context`, and after execution `rows`, `ms`, `status`, `message`).
  `before_execute` may stop the statement by raising an error;
  BrassDB.enterprise uses these for permissions and limits.

- clinic_id:

  The signed-in user's clinic. Default: the pool's clinic.

- id:

  Module id ('querychat').

- ...:

  Further arguments for `querychat::QueryChat$new()`.

- qc:

  The object returned by `brass_chat()`.

- actor:

  Who is asking: a user name or a list with `username` (and `user_id`).
  Default:
  [`brass_actor()`](https://brassbe1982.github.io/BrassDB/reference/brass_with_actor.md).

- session:

  The Shiny session.

- type:

  `"sidebar"`, `"ui"` (a card) or `"page"`.

- allow_attachments:

  Let users attach files to their messages. `FALSE` by default: an
  attachment goes to the model whatever `privacy` says.

## Value

A
[`querychat::QueryChat`](https://posit-dev.github.io/querychat/reference/QueryChat.html)
object. Use `$sidebar()`, `$ui()` or `$page()` in the UI (or
`brass_chat_ui()`) and `brass_chat_server()` in the server.

`brass_chat_server()`: what `qc$server()` returns
([`df()`](https://rdrr.io/r/stats/Fdist.html), `sql()`,
[`title()`](https://rdrr.io/r/graphics/title.html),
[`table()`](https://rdrr.io/r/base/table.html), `client`).

`brass_chat_ui()`: the UI.

## Details

- **Read-only, three times over.** Every statement passes
  [`brass_chat_check_sql()`](https://brassbe1982.github.io/BrassDB/reference/brass_chat_check_sql.md),
  then runs in a read-only transaction (PostgreSQL) or under
  `PRAGMA query_only` (SQLite), and on PostgreSQL under the role made by
  [`brass_chat_setup()`](https://brassbe1982.github.io/BrassDB/reference/brass_chat_setup.md),
  which can only `SELECT` the tables you list.

- **Only the tables you list.** Every other table and view, and every
  `brass_*` table, is refused by name.

- **Clinic scoping.** On PostgreSQL row-level security applies to the
  generated SQL as to the app's own; on SQLite and on DuckDB extracts
  the tables are filtered on `clinic_id` before the statement runs.

- **Budgets.** Statements run on the `report` workload pool when there
  is one
  ([`brass_workload_pools()`](https://brassbe1982.github.io/BrassDB/reference/brass_workload_pools.md)),
  with a statement timeout (PostgreSQL) and a row cap.

- **Privacy.** With `privacy = TRUE` (the default) the model is told the
  table structure and the question, never the rows: no value ranges or
  category lists in the schema (except those you declare in the data
  dictionary), no tool that sends results back, and errors stripped of
  quoted values. The rows go to the screen only.

- **A record.** Each statement is written to `brass_chat_log` (who,
  which clinic, the SQL, rows, time, outcome) and, when the platform has
  an audit table, to the audit log.

In the server function call `brass_chat_server()` rather than
`qc$server()`, so the statements carry the signed-in user and clinic.

## See also

[`vignette("ask-your-data", package = "BrassDB")`](https://brassbe1982.github.io/BrassDB/articles/ask-your-data.md)

## Examples

``` r
if (requireNamespace("querychat", quietly = TRUE)) {
  brass_pool(brass_config("sqlite", path = tempfile(fileext = ".db")))
  brass_execute("CREATE TABLE visits (id INTEGER PRIMARY KEY, day TEXT, doctor TEXT, fee REAL)")
  brass_chat_setup()
  qc <- brass_chat("visits", client = "openai/gpt-4.1")
  qc$table_names()
  brass_close()
}
```
