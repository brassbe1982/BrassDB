# SQLite compatibility functions, usable by the app login (<app>_owner -> <app>_app)
BrassDB::brass_install_sqlite_compat(pool = pool, grant_to = sub("_owner$", "_app", Sys.getenv("BRASSDB_PG_USER", "loadtest_owner")))
