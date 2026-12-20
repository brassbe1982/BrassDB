# Tests never pick up this machine's own pack settings.
withr::local_envvar(BRASSDB_LOCAL_PACKAGES = "", .local_envir = testthat::teardown_env())
withr::local_options(brassdb.local_packages = NULL, .local_envir = testthat::teardown_env())
