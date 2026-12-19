#' Clinic scoping
#'
#' One database serves one customer; each of the customer's sites (clinics)
#' has a `clinic_id`. On PostgreSQL, [brass_clinic_scope()] adds the column to
#' a table and a row-level security policy, so a login that does not own the
#' table only sees, inserts and changes the rows of the current clinic. The
#' current clinic is the setting `brass.clinic_id`: the pool sets it on every
#' connection from `brass_config(clinic_id = )`, and `brass_with_clinic()`
#' changes it for one transaction.
#'
#' Scoping fails closed: a connection with no clinic set sees no scoped rows,
#' and an insert without a clinic is refused (`clinic_id` is `NOT NULL` and its
#' default is the current clinic).
#'
#' Table owners and superusers bypass row-level security, as PostgreSQL
#' intends: migrations and backups run as the owner. Apps must connect with a
#' login that does not own the tables (CAIMS: `caims_app`).
#'
#' SQLite has no row-level security. There `brass_clinic_scope()` adds the
#' column only, and the app must filter by [brass_clinic_id()] itself.
#'
#' @param clinic_id The clinic, a positive whole number.
#' @param code A function with no arguments, or one taking the connection. It
#'   runs in a transaction ([brass_transaction()]); inside an open transaction
#'   it runs in a savepoint and the previous clinic is restored afterwards.
#' @param pool Pool name.
#' @return `brass_with_clinic()`: the value of `code`.
#' @export
#' @examples
#' brass_pool(brass_config("sqlite", path = tempfile(fileext = ".db"), clinic_id = 1))
#' brass_clinic_id()
#' brass_with_clinic(2, function() brass_clinic_id())
#' brass_close()
brass_with_clinic <- function(clinic_id, code, pool = "default") {
  clinic_id <- check_clinic_id(clinic_id)
  if (!is.function(code)) brass_abort("`code` must be a function.", class = "brassdb_config")
  ctx <- get_ctx(pool)
  old <- ctx$clinic_override
  brass_transaction(function(con) {
    on.exit({
      ctx$clinic_override <- old
      if (ctx$engine == "postgres" && !is.null(ctx$tx_con))
        try(set_clinic_setting(con, old %||% ctx$config$clinic_id, local = TRUE), silent = TRUE)
    }, add = TRUE)
    ctx$clinic_override <- clinic_id
    if (ctx$engine == "postgres") set_clinic_setting(con, clinic_id, local = TRUE)
    call_code(code, con)
  }, pool = pool)
}

#' @rdname brass_with_clinic
#' @return `brass_clinic_id()`: the current clinic of the pool, or `NA` when
#'   none is set.
#' @export
brass_clinic_id <- function(pool = "default") {
  ctx <- get_ctx(pool)
  ctx$clinic_override %||% ctx$config$clinic_id %||% NA_integer_
}

#' Add clinic scoping to tables
#'
#' For each table: adds `clinic_id` (existing rows get `existing`), an index on
#' it, and on PostgreSQL turns on row-level security with one policy,
#' `brass_clinic`, for reads and writes. Run it as the tables' owner, from a
#' migration. Running it again changes nothing.
#'
#' `brass_clinic_scope_sql()` returns the statements without running them, for
#' a migration file or a review.
#'
#' @param tables Table names.
#' @param existing Clinic given to the rows already in the tables.
#' @param column Column name, `"clinic_id"` by default.
#' @param engine `"postgres"` or `"sqlite"`.
#' @param pool Pool name.
#' @return `brass_clinic_scope()`: the tables scoped, invisibly.
#'   `brass_clinic_scope_sql()`: a character vector of statements.
#' @export
#' @examples
#' brass_clinic_scope_sql("patients", existing = 1)
brass_clinic_scope <- function(tables, existing = 1L, column = "clinic_id", pool = "default") {
  ctx <- get_ctx(pool)
  existing <- check_clinic_id(existing)
  brass_transaction(function(con) {
    for (t in tables) {
      has <- column %in% table_columns(ctx, con, t)
      for (sql in clinic_scope_sql(t, existing, column, ctx$engine, has_column = has))
        tx_exec(ctx, con, sql)
    }
  }, pool = pool)
  invisible(tables)
}

#' @rdname brass_clinic_scope
#' @export
brass_clinic_scope_sql <- function(tables, existing = 1L, column = "clinic_id", engine = "postgres") {
  existing <- check_clinic_id(existing)
  engine <- match.arg(engine, c("postgres", "sqlite"))
  unlist(lapply(tables, clinic_scope_sql, existing = existing, column = column, engine = engine))
}

#' Which tables are clinic scoped
#'
#' @param pool Pool name.
#' @return A data frame: `table`, `has_column`, and on PostgreSQL `rls` (row
#'   level security on), `forced` and `policy` (the `brass_clinic` policy exists).
#' @export
brass_clinic_status <- function(pool = "default") {
  ctx <- get_ctx(pool)
  with_connection(ctx, function(con) {
    if (ctx$engine == "postgres") {
      DBI::dbGetQuery(con, "
        SELECT c.relname AS \"table\",
               EXISTS (SELECT 1 FROM pg_attribute a WHERE a.attrelid = c.oid AND a.attname = 'clinic_id' AND NOT a.attisdropped) AS has_column,
               c.relrowsecurity AS rls, c.relforcerowsecurity AS forced,
               EXISTS (SELECT 1 FROM pg_policy p WHERE p.polrelid = c.oid AND p.polname = 'brass_clinic') AS policy
        FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace
        WHERE c.relkind IN ('r', 'p') AND n.nspname = current_schema()
        ORDER BY 1")
    } else {
      tabs <- DBI::dbGetQuery(con, "SELECT name FROM sqlite_master WHERE type = 'table' AND name NOT LIKE 'sqlite_%' ORDER BY name")$name
      data.frame(table = tabs,
                 has_column = vapply(tabs, function(t) "clinic_id" %in% DBI::dbListFields(con, t), logical(1)),
                 row.names = NULL)
    }
  })
}

# ---- internals ----

clinic_expr <- "NULLIF(current_setting('brass.clinic_id', true), '')::integer"

clinic_scope_sql <- function(table, existing, column = "clinic_id", engine = "postgres", has_column = FALSE) {
  if (!grepl("^[A-Za-z_][A-Za-z0-9_]*$", table)) brass_abort(paste("Not a plain table name:", table), class = "brassdb_sql")
  if (!grepl("^[A-Za-z_][A-Za-z0-9_]*$", column)) brass_abort(paste("Not a plain column name:", column), class = "brassdb_sql")
  q <- function(x) paste0('"', x, '"')
  idx <- q(paste0("idx_", table, "_", column))
  if (engine == "sqlite") {
    return(c(
      if (!has_column) sprintf("ALTER TABLE %s ADD COLUMN %s INTEGER NOT NULL DEFAULT %d", q(table), q(column), existing),
      sprintf("CREATE INDEX IF NOT EXISTS %s ON %s (%s)", idx, q(table), q(column))))
  }
  c(sprintf("ALTER TABLE %s ADD COLUMN IF NOT EXISTS %s integer NOT NULL DEFAULT %d", q(table), q(column), existing),
    sprintf("ALTER TABLE %s ALTER COLUMN %s SET DEFAULT %s", q(table), q(column), clinic_expr),
    sprintf("CREATE INDEX IF NOT EXISTS %s ON %s (%s)", idx, q(table), q(column)),
    sprintf("ALTER TABLE %s ENABLE ROW LEVEL SECURITY", q(table)),
    sprintf("DROP POLICY IF EXISTS brass_clinic ON %s", q(table)),
    sprintf("CREATE POLICY brass_clinic ON %s USING (%s = %s) WITH CHECK (%s = %s)",
            q(table), q(column), clinic_expr, q(column), clinic_expr))
}

check_clinic_id <- function(x) {
  if (length(x) != 1 || is.na(suppressWarnings(as.integer(x))) || as.numeric(x) != as.integer(x) || as.integer(x) < 1)
    brass_abort("`clinic_id` must be one positive whole number.", class = "brassdb_config")
  as.integer(x)
}

set_clinic_setting <- function(con, clinic_id, local = FALSE) {
  DBI::dbGetQuery(con, sprintf("SELECT set_config('brass.clinic_id', $1, %s)", if (isTRUE(local)) "true" else "false"),
                  params = list(if (is.null(clinic_id) || is.na(clinic_id)) "" else as.character(clinic_id)))
  invisible()
}

table_columns <- function(ctx, con, table) {
  if (ctx$engine == "sqlite") return(DBI::dbListFields(con, table))
  DBI::dbGetQuery(con, "SELECT column_name FROM information_schema.columns WHERE table_schema = current_schema() AND table_name = $1",
                  params = list(table))$column_name
}
