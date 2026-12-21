## Submission

This is a new submission: the first CRAN release of BrassDB.

## Test environments

* Ubuntu 24.04, R 4.6.2: `R CMD check --as-cran`, without a database server
  (as on CRAN) and with PostgreSQL 16 for the tests that need one.
* GitHub Actions: ubuntu-latest (R release, with PostgreSQL) and
  windows-latest (R release).
* Windows 11, R 4.6: `R CMD check --as-cran` on the maintainer's computer.
* win-builder: R-devel (2026-12-18 r91115 ucrt), 1 NOTE.

## R CMD check results

0 errors | 0 warnings | 1 note

* "New submission."
* "reactives" in DESCRIPTION is not misspelled: it is the standard term for
  reactive expressions in 'shiny'.

## Notes for the reviewers

* Tests that need a PostgreSQL server skip unless `BRASSDB_PG_HOST` is set;
  long-running tests use `skip_on_cran()`.
* Examples write only to `tempdir()`. Examples that need PostgreSQL use
  `@examplesIf` on `BRASSDB_PG_HOST`; the examples that build a deployment
  pack or contact a language-model provider run only in interactive sessions,
  because they download packages or need an account with a provider.
* The package never writes to the user's home directory or working
  directory unless a path is given by the caller.
