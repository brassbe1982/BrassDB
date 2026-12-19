# Screens refresh when notes change; on PostgreSQL each clinic sees its own
# notes only (row-level security, clinic from BRASSDB_CLINIC_ID).
brass_watch_table("notes", pool = pool)
{{scope_line}}
