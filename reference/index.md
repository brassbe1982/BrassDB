# Package index

## Platform kit

- [`brass_new_platform()`](https://brassbe1982.github.io/BrassDB/reference/brass_new_platform.md)
  : Start a new BRASS platform on BrassDB
- [`brass_audit_chain_setup()`](https://brassbe1982.github.io/BrassDB/reference/brass_audit_chain_setup.md)
  [`brass_audit_seal()`](https://brassbe1982.github.io/BrassDB/reference/brass_audit_chain_setup.md)
  [`brass_audit_verify()`](https://brassbe1982.github.io/BrassDB/reference/brass_audit_chain_setup.md)
  [`brass_audit_seal_handler()`](https://brassbe1982.github.io/BrassDB/reference/brass_audit_chain_setup.md)
  : Tamper-evident audit log
- [`brass_document_policy()`](https://brassbe1982.github.io/BrassDB/reference/brass_document_policy.md)
  : Scan and access rules for documents
- [`brass_scan_clamav()`](https://brassbe1982.github.io/BrassDB/reference/brass_scan_clamav.md)
  : Scan uploads with ClamAV
- [`brass_export()`](https://brassbe1982.github.io/BrassDB/reference/brass_export.md)
  [`brass_export_handler()`](https://brassbe1982.github.io/BrassDB/reference/brass_export.md)
  [`brass_export_result()`](https://brassbe1982.github.io/BrassDB/reference/brass_export.md)
  : Exports as background jobs

## Live data and analytics

- [`brass_emit()`](https://brassbe1982.github.io/BrassDB/reference/brass_emit.md)
  [`brass_outbox_dispatch()`](https://brassbe1982.github.io/BrassDB/reference/brass_emit.md)
  [`brass_outbox_worker()`](https://brassbe1982.github.io/BrassDB/reference/brass_emit.md)
  [`brass_outbox_status()`](https://brassbe1982.github.io/BrassDB/reference/brass_emit.md)
  [`brass_outbox_retry()`](https://brassbe1982.github.io/BrassDB/reference/brass_emit.md)
  [`brass_outbox_prune()`](https://brassbe1982.github.io/BrassDB/reference/brass_emit.md)
  : Transactional outbox
- [`brass_outbox_setup()`](https://brassbe1982.github.io/BrassDB/reference/brass_outbox_setup.md)
  : Create the outbox table
- [`brass_watch_table()`](https://brassbe1982.github.io/BrassDB/reference/brass_watch_table.md)
  [`brass_notify()`](https://brassbe1982.github.io/BrassDB/reference/brass_watch_table.md)
  [`brass_on_change()`](https://brassbe1982.github.io/BrassDB/reference/brass_watch_table.md)
  [`brass_live()`](https://brassbe1982.github.io/BrassDB/reference/brass_watch_table.md)
  [`brass_live_query()`](https://brassbe1982.github.io/BrassDB/reference/brass_watch_table.md)
  : Live data: refresh screens when the data changes, in every R process
- [`brass_analytics_setup()`](https://brassbe1982.github.io/BrassDB/reference/brass_analytics_setup.md)
  [`brass_analytics_refresh()`](https://brassbe1982.github.io/BrassDB/reference/brass_analytics_setup.md)
  [`brass_analytics()`](https://brassbe1982.github.io/BrassDB/reference/brass_analytics_setup.md)
  [`brass_analytics_freshness()`](https://brassbe1982.github.io/BrassDB/reference/brass_analytics_setup.md)
  [`brass_analytics_check()`](https://brassbe1982.github.io/BrassDB/reference/brass_analytics_setup.md)
  [`brass_analytics_handler()`](https://brassbe1982.github.io/BrassDB/reference/brass_analytics_setup.md)
  : Analytics on DuckDB, kept away from transactional work

## Scale and deployment

- [`brass_lock()`](https://brassbe1982.github.io/BrassDB/reference/brass_lock.md)
  : Lock one key for the rest of a transaction
- [`brass_next_number()`](https://brassbe1982.github.io/BrassDB/reference/brass_next_number.md)
  : Gap-free numbers for invoices, receipts and other series
- [`brass_scan_serial_patterns()`](https://brassbe1982.github.io/BrassDB/reference/brass_scan_serial_patterns.md)
  : Find code that relies on one writer at a time
- [`brass_workload_pools()`](https://brassbe1982.github.io/BrassDB/reference/brass_workload_pools.md)
  [`brass_with_workload()`](https://brassbe1982.github.io/BrassDB/reference/brass_workload_pools.md)
  : Separate connection budgets for interactive, report and job work
- [`brass_pool_budget()`](https://brassbe1982.github.io/BrassDB/reference/brass_pool_budget.md)
  : Size the connection pools of a multi-process deployment
- [`brass_heartbeat()`](https://brassbe1982.github.io/BrassDB/reference/brass_heartbeat.md)
  [`brass_runtime_start()`](https://brassbe1982.github.io/BrassDB/reference/brass_heartbeat.md)
  [`brass_runtime_status()`](https://brassbe1982.github.io/BrassDB/reference/brass_heartbeat.md)
  [`brass_runtime_prune()`](https://brassbe1982.github.io/BrassDB/reference/brass_heartbeat.md)
  : Cross-process heartbeats and metrics
- [`brass_doctor()`](https://brassbe1982.github.io/BrassDB/reference/brass_doctor.md)
  : Check a BrassDB deployment end to end
- [`brass_pack()`](https://brassbe1982.github.io/BrassDB/reference/brass_pack.md)
  : Build one install pack for a Shiny platform and its data stack
- [`brass_pack_local_packages()`](https://brassbe1982.github.io/BrassDB/reference/brass_pack_local_packages.md)
  : Source tarballs a build machine always ships in its packs
- [`brass_pg_settings()`](https://brassbe1982.github.io/BrassDB/reference/brass_pg_settings.md)
  : PostgreSQL memory settings for a server

## Pools and configuration

- [`brass_config()`](https://brassbe1982.github.io/BrassDB/reference/brass_config.md)
  : Build a BrassDB configuration
- [`brass_pool()`](https://brassbe1982.github.io/BrassDB/reference/brass_pool.md)
  : Open a bounded connection pool
- [`brass_pools()`](https://brassbe1982.github.io/BrassDB/reference/brass_pools.md)
  : List the open pools
- [`brass_pool_for()`](https://brassbe1982.github.io/BrassDB/reference/brass_pool_for.md)
  : Pool name for a SQLite file
- [`brass_close()`](https://brassbe1982.github.io/BrassDB/reference/brass_close.md)
  : Close a pool
- [`brass_close_path()`](https://brassbe1982.github.io/BrassDB/reference/brass_close_path.md)
  : Close the pool of a SQLite file
- [`brass_engine()`](https://brassbe1982.github.io/BrassDB/reference/brass_engine.md)
  : Engine behind a pool name or SQLite path
- [`brass_engines()`](https://brassbe1982.github.io/BrassDB/reference/brass_engines.md)
  : Engines supported by this version of BrassDB
- [`brass_health()`](https://brassbe1982.github.io/BrassDB/reference/brass_health.md)
  : Health check

## Queries and transactions

- [`brass_query()`](https://brassbe1982.github.io/BrassDB/reference/brass_query.md)
  [`brass_execute()`](https://brassbe1982.github.io/BrassDB/reference/brass_query.md)
  : Run parameterised SQL
- [`brass_insert()`](https://brassbe1982.github.io/BrassDB/reference/brass_insert.md)
  : Insert one row and return its new key
- [`brass_upsert()`](https://brassbe1982.github.io/BrassDB/reference/brass_upsert.md)
  : Insert or update one row
- [`brass_bulk_insert()`](https://brassbe1982.github.io/BrassDB/reference/brass_bulk_insert.md)
  : Load many rows at once
- [`brass_transaction()`](https://brassbe1982.github.io/BrassDB/reference/brass_transaction.md)
  [`brass_in_transaction()`](https://brassbe1982.github.io/BrassDB/reference/brass_transaction.md)
  : Run code in a transaction
- [`brass_with_connection()`](https://brassbe1982.github.io/BrassDB/reference/brass_with_connection.md)
  : Run code with a pooled connection
- [`brass_ident()`](https://brassbe1982.github.io/BrassDB/reference/brass_ident.md)
  : Quote an identifier for the pool's engine

## Moving an existing app (transition API)

- [`brass_connect()`](https://brassbe1982.github.io/BrassDB/reference/brass_connect.md)
  [`brass_release()`](https://brassbe1982.github.io/BrassDB/reference/brass_connect.md)
  : Pooled connections for legacy code
- [`brass_with_transaction()`](https://brassbe1982.github.io/BrassDB/reference/brass_with_transaction.md)
  [`brass_begin()`](https://brassbe1982.github.io/BrassDB/reference/brass_with_transaction.md)
  [`brass_commit()`](https://brassbe1982.github.io/BrassDB/reference/brass_with_transaction.md)
  [`brass_rollback()`](https://brassbe1982.github.io/BrassDB/reference/brass_with_transaction.md)
  : Transactions on a legacy connection
- [`brass_open_connections()`](https://brassbe1982.github.io/BrassDB/reference/brass_open_connections.md)
  : Connections checked out with brass_connect() and not yet released
- [`dbConnect(`*`<BrassCompatDriver>`*`)`](https://brassbe1982.github.io/BrassDB/reference/brass_sqlite_sql.md)
  [`dbSendQuery(`*`<BrassCompatConnection>`*`,`*`<character>`*`)`](https://brassbe1982.github.io/BrassDB/reference/brass_sqlite_sql.md)
  [`brass_sqlite_sql()`](https://brassbe1982.github.io/BrassDB/reference/brass_sqlite_sql.md)
  : SQL written for SQLite, for PostgreSQL
- [`brass_install_sqlite_compat()`](https://brassbe1982.github.io/BrassDB/reference/brass_install_sqlite_compat.md)
  : Install the SQLite compatibility functions in PostgreSQL
- [`brass_drop_redirected()`](https://brassbe1982.github.io/BrassDB/reference/brass_drop_redirected.md)
  : Drop the PostgreSQL databases made for redirected SQLite paths

## Portable SQL

- [`brass_sql_now()`](https://brassbe1982.github.io/BrassDB/reference/brass_sql.md)
  [`brass_sql_today()`](https://brassbe1982.github.io/BrassDB/reference/brass_sql.md)
  [`brass_sql_date()`](https://brassbe1982.github.io/BrassDB/reference/brass_sql.md)
  [`brass_sql_date_add()`](https://brassbe1982.github.io/BrassDB/reference/brass_sql.md)
  [`brass_sql_period()`](https://brassbe1982.github.io/BrassDB/reference/brass_sql.md)
  [`brass_sql_bool()`](https://brassbe1982.github.io/BrassDB/reference/brass_sql.md)
  [`brass_sql_identity()`](https://brassbe1982.github.io/BrassDB/reference/brass_sql.md)
  : SQL fragments that differ between engines

## Audit

- [`brass_audit()`](https://brassbe1982.github.io/BrassDB/reference/brass_audit.md)
  : Write an audit row in the current transaction
- [`brass_audit_setup()`](https://brassbe1982.github.io/BrassDB/reference/brass_audit_setup.md)
  : Create the audit table if it does not exist
- [`brass_with_actor()`](https://brassbe1982.github.io/BrassDB/reference/brass_with_actor.md)
  [`brass_actor()`](https://brassbe1982.github.io/BrassDB/reference/brass_with_actor.md)
  : Set the actor for audit rows

## Migrations, copy and schema

- [`brass_migrate()`](https://brassbe1982.github.io/BrassDB/reference/brass_migrate.md)
  : Apply versioned migrations
- [`brass_migration_status()`](https://brassbe1982.github.io/BrassDB/reference/brass_migration_status.md)
  : Migration status
- [`brass_copy_database()`](https://brassbe1982.github.io/BrassDB/reference/brass_copy_database.md)
  : Copy a SQLite database to PostgreSQL
- [`brass_translate_schema()`](https://brassbe1982.github.io/BrassDB/reference/brass_translate_schema.md)
  : Translate a SQLite schema to PostgreSQL
- [`brass_write_schema()`](https://brassbe1982.github.io/BrassDB/reference/brass_write_schema.md)
  : Write a translated schema to a SQL file for review
- [`brass_table_checksum()`](https://brassbe1982.github.io/BrassDB/reference/brass_table_checksum.md)
  : Checksum of a table's values
- [`brass_check_sqlite_file()`](https://brassbe1982.github.io/BrassDB/reference/brass_check_sqlite_file.md)
  : Check a SQLite file before using it

## Backup and restore

- [`brass_backup()`](https://brassbe1982.github.io/BrassDB/reference/brass_backup.md)
  : Back up a database online
- [`brass_check_backup()`](https://brassbe1982.github.io/BrassDB/reference/brass_check_backup.md)
  : Check a backup file before restoring it
- [`brass_restore()`](https://brassbe1982.github.io/BrassDB/reference/brass_restore.md)
  : Restore a database from a BrassDB backup

## Clinics

- [`brass_with_clinic()`](https://brassbe1982.github.io/BrassDB/reference/brass_with_clinic.md)
  [`brass_clinic_id()`](https://brassbe1982.github.io/BrassDB/reference/brass_with_clinic.md)
  : Clinic scoping
- [`brass_clinic_scope()`](https://brassbe1982.github.io/BrassDB/reference/brass_clinic_scope.md)
  [`brass_clinic_scope_sql()`](https://brassbe1982.github.io/BrassDB/reference/brass_clinic_scope.md)
  : Add clinic scoping to tables
- [`brass_core_scope()`](https://brassbe1982.github.io/BrassDB/reference/brass_core_scope.md)
  [`brass_with_all_clinics()`](https://brassbe1982.github.io/BrassDB/reference/brass_core_scope.md)
  : Clinic scoping for BrassDB's own tables
- [`brass_clinic_status()`](https://brassbe1982.github.io/BrassDB/reference/brass_clinic_status.md)
  : Which tables are clinic scoped

## Documents

- [`brass_document_put()`](https://brassbe1982.github.io/BrassDB/reference/brass_document_put.md)
  [`brass_document_get()`](https://brassbe1982.github.io/BrassDB/reference/brass_document_put.md)
  [`brass_document_info()`](https://brassbe1982.github.io/BrassDB/reference/brass_document_put.md)
  [`brass_document_delete()`](https://brassbe1982.github.io/BrassDB/reference/brass_document_put.md)
  : Document store
- [`brass_document_setup()`](https://brassbe1982.github.io/BrassDB/reference/brass_document_setup.md)
  : Create the document table
- [`brass_document_reconcile()`](https://brassbe1982.github.io/BrassDB/reference/brass_document_reconcile.md)
  : Check the document store against its metadata
- [`brass_document_types()`](https://brassbe1982.github.io/BrassDB/reference/brass_document_types.md)
  : File types the document store accepts

## Background jobs

- [`brass_job_submit()`](https://brassbe1982.github.io/BrassDB/reference/brass_job_submit.md)
  [`brass_job_status()`](https://brassbe1982.github.io/BrassDB/reference/brass_job_submit.md)
  [`brass_job_result()`](https://brassbe1982.github.io/BrassDB/reference/brass_job_submit.md)
  [`brass_job_cancel()`](https://brassbe1982.github.io/BrassDB/reference/brass_job_submit.md)
  : Background jobs
- [`brass_job_worker()`](https://brassbe1982.github.io/BrassDB/reference/brass_job_worker.md)
  [`brass_job_recover()`](https://brassbe1982.github.io/BrassDB/reference/brass_job_worker.md)
  : Run background jobs
- [`brass_job_progress()`](https://brassbe1982.github.io/BrassDB/reference/brass_job_progress.md)
  : Report a job's progress from its handler
- [`brass_job_setup()`](https://brassbe1982.github.io/BrassDB/reference/brass_job_setup.md)
  : Create the jobs table

## Metrics

- [`brass_metrics()`](https://brassbe1982.github.io/BrassDB/reference/brass_metrics.md)
  [`brass_metrics_reset()`](https://brassbe1982.github.io/BrassDB/reference/brass_metrics.md)
  : Pool metrics
- [`brass_metrics_write()`](https://brassbe1982.github.io/BrassDB/reference/brass_metrics_write.md)
  : Write a metrics snapshot to a table

## Ask your data (assistant)

- [`brass_chat()`](https://brassbe1982.github.io/BrassDB/reference/brass_chat.md)
  [`brass_chat_server()`](https://brassbe1982.github.io/BrassDB/reference/brass_chat.md)
  [`brass_chat_ui()`](https://brassbe1982.github.io/BrassDB/reference/brass_chat.md)
  : Ask the data: questions in plain language, answered with governed
  SQL
- [`brass_chat_source_spec()`](https://brassbe1982.github.io/BrassDB/reference/brass_chat_source_spec.md)
  [`brass_chat_source()`](https://brassbe1982.github.io/BrassDB/reference/brass_chat_source_spec.md)
  : The governed data source behind brass_chat()
- [`brass_chat_check_sql()`](https://brassbe1982.github.io/BrassDB/reference/brass_chat_check_sql.md)
  : Check a generated SQL statement before it runs
- [`brass_chat_client()`](https://brassbe1982.github.io/BrassDB/reference/brass_chat_client.md)
  [`brass_chat_providers()`](https://brassbe1982.github.io/BrassDB/reference/brass_chat_client.md)
  : The model behind the assistant
- [`brass_chat_dictionary()`](https://brassbe1982.github.io/BrassDB/reference/brass_chat_dictionary.md)
  : Draft a data dictionary for the assistant from the database
- [`brass_chat_greeting()`](https://brassbe1982.github.io/BrassDB/reference/brass_chat_greeting.md)
  : A greeting for the assistant, without calling the model
- [`brass_chat_setup()`](https://brassbe1982.github.io/BrassDB/reference/brass_chat_setup.md)
  : Prepare a database for the assistant
- [`brass_chat_history()`](https://brassbe1982.github.io/BrassDB/reference/brass_chat_history.md)
  : The record of what the assistant ran
- [`brass_chat_status()`](https://brassbe1982.github.io/BrassDB/reference/brass_chat_status.md)
  [`brass_chat_ping()`](https://brassbe1982.github.io/BrassDB/reference/brass_chat_status.md)
  : Is the assistant ready?

## Package

- [`BrassDB`](https://brassbe1982.github.io/BrassDB/reference/BrassDB-package.md)
  [`BrassDB-package`](https://brassbe1982.github.io/BrassDB/reference/BrassDB-package.md)
  : BrassDB: governed database access for BRASS DIGITAL LAB 'shiny'
  applications
