# BrassDB's own tables: audit log with its hash chain, documents, jobs,
# outbox. On the server this runs as the owner login (<app>_owner); the app
# login (<app>_app) then gets no UPDATE or DELETE on the audit log.
brass_audit_setup(pool = pool)
me <- if (brass_engine(pool) == "postgres") brass_query("SELECT current_user AS u", pool = pool)$u else ""
brass_audit_chain_setup(app_role = if (grepl("_owner$", me)) sub("_owner$", "_app", me), pool = pool)
brass_document_setup(pool = pool)
brass_job_setup(pool = pool)
brass_outbox_setup(pool = pool)
