for (engine in test_engines()) {
  test_that(paste0("[", engine, "] sealed audit rows detect edits, deletes and rewrites"), {
    local_pool(engine)
    brass_audit_setup(); brass_audit_chain_setup()
    write <- function(i) brass_with_actor("caissiere", function()
      brass_transaction(function() brass_audit("payment", "caisse", record_id = i, new_value = list(amount = i * 100))))
    for (i in 1:5) write(i)
    expect_equal(brass_audit_verify()$unsealed, 5)
    af <- withr::local_tempfile(fileext = ".csv")
    s <- brass_audit_seal(anchor_file = af)
    expect_equal(s$sealed, 5L); expect_equal(s$head_seq, 5)
    for (i in 6:8) write(i)
    expect_equal(brass_audit_seal(batch = 2, anchor_file = af)$sealed, 2L)
    expect_equal(brass_audit_seal(anchor_file = af)$sealed, 1L)
    expect_equal(brass_audit_seal()$sealed, 0L)
    v <- brass_audit_verify(anchor_file = af)
    expect_true(v$ok); expect_equal(v$checked, 8); expect_equal(v$unsealed, 0)
    expect_equal(length(readLines(af)), 3L)

    # an edit is found at its row
    brass_execute("UPDATE brass_audit_log SET new_value = 'amount=1' WHERE record_id = 3")
    v <- brass_audit_verify()
    expect_false(v$ok); expect_equal(v$first_bad_seq, 3); expect_match(v$problem, "does not match")
    brass_execute("UPDATE brass_audit_log SET new_value = 'amount=300' WHERE record_id = 3")
    expect_true(brass_audit_verify()$ok)

    # a deleted row leaves a hole
    keep <- brass_query("SELECT * FROM brass_audit_log WHERE record_id = 4")
    brass_execute("DELETE FROM brass_audit_log WHERE record_id = 4")
    v <- brass_audit_verify()
    expect_false(v$ok); expect_equal(v$first_bad_seq, 4); expect_match(v$problem, "missing")

    # rewriting the whole chain after the delete is caught by the anchors
    brass_execute("UPDATE brass_audit_log SET chain_seq = NULL, chain_hash = NULL")
    brass_execute("DELETE FROM brass_audit_anchor")
    brass_audit_seal()
    expect_true(brass_audit_verify()$ok)              # the database alone looks fine...
    v <- brass_audit_verify(anchor_file = af)          # ...the file outside it does not
    expect_false(v$ok); expect_match(v$problem, "anchor")
    expect_error(brass_audit_seal(restart = TRUE, anchor_file = af), class = "brassdb_audit")
  })
}

test_that("[postgres] the app login cannot rewrite the audit table but can seal it", {
  skip_if(!"postgres" %in% test_engines(), "PostgreSQL not configured")
  cfg <- local_pool("postgres")
  brass_audit_setup(); brass_audit_chain_setup()
  brass_execute("DROP ROLE IF EXISTS brass_chain_app")
  brass_execute("CREATE ROLE brass_chain_app LOGIN PASSWORD 'chainpw'")
  withr::defer({ try(brass_execute("DROP OWNED BY brass_chain_app"), silent = TRUE); try(brass_execute("DROP ROLE brass_chain_app"), silent = TRUE) })
  brass_execute(sprintf("GRANT USAGE ON SCHEMA %s TO brass_chain_app", brass_query("SELECT current_schema() AS s")$s))
  brass_execute(sprintf("GRANT USAGE ON ALL SEQUENCES IN SCHEMA %s TO brass_chain_app", attr(cfg, "schema")))
  brass_audit_chain_setup(app_role = "brass_chain_app")
  app <- cfg; app$user <- "brass_chain_app"; app$password <- "chainpw"
  brass_pool(app, name = "app"); withr::defer(brass_close("app"))
  brass_audit("login", "auth", pool = "app")
  expect_equal(brass_audit_seal(pool = "app")$sealed, 1L)
  expect_error(brass_execute("UPDATE brass_audit_log SET new_value = 'x'", pool = "app"))
  expect_error(brass_execute("DELETE FROM brass_audit_log", pool = "app"))
  expect_true(brass_audit_verify(pool = "app")$ok)
})
