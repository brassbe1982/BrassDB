# BrassDB 0.12.0: progress, heartbeat and cancel columns on brass_jobs, and
# clinic_id on the audit log. Both setups only add what is missing, so this
# is safe on a platform made with 0.12.0 too. A platform made with an older
# BrassDB: copy this file into its migrations/ folder before upgrading.
brass_audit_setup(pool = pool)
brass_job_setup(pool = pool)
