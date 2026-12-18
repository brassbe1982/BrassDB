#' BrassDB: governed database access for BRASS DIGITAL LAB 'shiny' applications
#'
#' BrassDB sits between 'shiny' modules and the database engines. Application
#' code calls `brass_*()` functions and never calls `DBI::dbConnect()` itself,
#' so pooling, transactions, audit, migrations and clinic scoping apply in one
#' place on every engine.
#'
#' Version 0.1 is the core layer: configuration and a bounded pool
#' ([brass_config()], [brass_pool()]), parameterised statements
#' ([brass_query()], [brass_execute()], [brass_insert()]), transactions with
#' savepoints and bounded retry ([brass_transaction()]), audit in the same
#' transaction ([brass_audit()]) and metrics ([brass_metrics()], [brass_health()]).
#'
#' Errors are classed conditions inheriting from `brassdb_error`:
#' `brassdb_busy`, `brassdb_deadlock`, `brassdb_serialization`,
#' `brassdb_timeout`, `brassdb_constraint`, `brassdb_connection`,
#' `brassdb_pool_exhausted`, `brassdb_config`, `brassdb_no_pool`, `brassdb_sql`.
#'
#' @keywords internal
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
