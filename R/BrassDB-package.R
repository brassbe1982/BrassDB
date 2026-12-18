#' BrassDB: governed database access for BRASS DIGITAL LAB 'shiny' applications
#'
#' BrassDB sits between 'shiny' modules and the database engines. Application
#' code calls `brass_*()` functions and never calls `DBI::dbConnect()` itself,
#' so pooling, transactions, audit, migrations and clinic scoping apply in one
#' place on every engine.
#'
#' Version 0.0 is the phase 0 skeleton: no exported functions yet. The core
#' layer arrives in version 0.1 (phase 1 of the development plan).
#'
#' @keywords internal
#' @importFrom DBI dbConnect dbDisconnect
#' @importFrom pool dbPool poolClose
#' @importFrom RSQLite SQLite
#' @importFrom RPostgres Postgres
"_PACKAGE"

## usethis namespace: start
## usethis namespace: end
NULL

#' Engines supported by this version of BrassDB
#'
#' @return A character vector of engine names.
#' @export
#' @examples
#' brass_engines()
brass_engines <- function() {
  c("sqlite", "postgres")
}
