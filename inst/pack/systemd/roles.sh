#!/bin/bash
# First start of the database container only: the app's logins and database.
# Owner runs migrations and owns the tables; app is what Shiny connects as
# (row-level security applies to it); backup reads everything (BYPASSRLS).
set -euo pipefail
psql -v ON_ERROR_STOP=1 --username "$POSTGRES_USER" <<SQL
CREATE ROLE {{app}}_owner LOGIN PASSWORD '${BRASS_OWNER_PASSWORD}';
CREATE ROLE {{app}}_app LOGIN PASSWORD '${BRASS_APP_PASSWORD}';
CREATE ROLE {{app}}_backup LOGIN BYPASSRLS PASSWORD '${BRASS_BACKUP_PASSWORD}';
GRANT pg_monitor TO {{app}}_app, {{app}}_backup;
-- the assistant's statements run under this role: SELECT on the tables it is given, nothing else
CREATE ROLE {{app}}_ask NOLOGIN;
GRANT {{app}}_ask TO {{app}}_app;
CREATE DATABASE {{app}} OWNER {{app}}_owner;
\connect {{app}}
REVOKE CREATE ON SCHEMA public FROM PUBLIC;
ALTER SCHEMA public OWNER TO {{app}}_owner;
GRANT USAGE ON SCHEMA public TO {{app}}_app, {{app}}_backup;
GRANT CREATE ON SCHEMA public TO {{app}}_app;
ALTER DEFAULT PRIVILEGES FOR ROLE {{app}}_owner IN SCHEMA public GRANT SELECT, INSERT, UPDATE, DELETE ON TABLES TO {{app}}_app;
ALTER DEFAULT PRIVILEGES FOR ROLE {{app}}_owner IN SCHEMA public GRANT USAGE, SELECT ON SEQUENCES TO {{app}}_app;
ALTER DEFAULT PRIVILEGES FOR ROLE {{app}}_owner IN SCHEMA public GRANT SELECT ON TABLES TO {{app}}_backup;
ALTER DEFAULT PRIVILEGES FOR ROLE {{app}}_owner IN SCHEMA public GRANT SELECT ON SEQUENCES TO {{app}}_backup;
-- tables the app creates at run time (brass_counters, brass_runtime, ...) must be in the backups too
ALTER DEFAULT PRIVILEGES FOR ROLE {{app}}_app IN SCHEMA public GRANT SELECT ON TABLES TO {{app}}_backup;
ALTER DEFAULT PRIVILEGES FOR ROLE {{app}}_app IN SCHEMA public GRANT SELECT ON SEQUENCES TO {{app}}_backup;
SQL
