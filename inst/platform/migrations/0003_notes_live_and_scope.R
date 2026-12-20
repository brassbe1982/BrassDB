# Screens refresh when notes change. On PostgreSQL each clinic (site) sees its
# own notes only, and its own documents, jobs and events (row-level security,
# clinic from BRASSDB_CLINIC_ID or brass_with_clinic()).
brass_watch_table("notes", pool = pool)
{{scope_line}}
