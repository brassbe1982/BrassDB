pump <- function(cond, seconds = 3) {
  t_end <- Sys.time() + seconds
  while (!cond() && Sys.time() < t_end) later::run_now(0.02)
  cond()
}

for (engine in test_engines()) {
  test_that(paste0("[", engine, "] watched tables announce committed changes only"), {
    local_pool(engine)
    brass_execute(sprintf("CREATE TABLE queue (%s, name TEXT)", id_col(engine)))
    expect_identical(brass_watch_table("queue"), "brass_t_queue")
    hits <- character()
    stop_it <- brass_on_change("queue", function(ch) hits <<- c(hits, ch), interval = 0.02)
    withr::defer(stop_it())
    brass_execute("INSERT INTO queue (name) VALUES ('A')")
    expect_true(pump(function() length(hits) >= 1))
    expect_equal(unique(hits), "brass_t_queue")
    n <- length(hits)
    try(brass_transaction(function() { brass_execute("INSERT INTO queue (name) VALUES ('B')"); stop("no") }), silent = TRUE)
    pump(function() FALSE, 0.3)
    expect_equal(length(hits), n)
    brass_transaction(function() brass_notify("ward_board"))
    stop2 <- brass_on_change("ward_board", function(ch) hits <<- c(hits, ch), interval = 0.02)
    withr::defer(stop2())
    pump(function() FALSE, 0.2)
    brass_notify("ward_board")
    expect_true(pump(function() "ward_board" %in% hits))
    expect_error(brass_notify("bad name!"), class = "brassdb_config")
  })
}

test_that("[postgres] a commit in another process reaches this one within a fraction of a second", {
  skip_on_cran()
  skip_if(!"postgres" %in% test_engines(), "PostgreSQL not configured")
  skip_if_not_installed("callr")
  cfg <- local_pool("postgres")
  brass_execute("CREATE TABLE board (id INTEGER)")
  brass_watch_table("board")
  got <- NULL
  stop_it <- brass_on_change("board", function(ch) got <<- Sys.time(), interval = 0.01)
  withr::defer(stop_it())
  pump(function() FALSE, 0.2)
  writer <- function(cfg) {
    BrassDB::brass_pool(cfg); on.exit(BrassDB::brass_close())
    BrassDB::brass_execute("INSERT INTO board VALUES (1)")
    Sys.time()
  }
  sent <- callr::r(writer, args = list(cfg = cfg))
  expect_true(pump(function() !is.null(got), 5))
  expect_lt(as.numeric(difftime(got, sent, units = "secs")), 0.5)
})

test_that("brass_live gives Shiny a reactive that changes on commit", {
  skip_if_not_installed("shiny")
  local_pool("sqlite")
  brass_execute("CREATE TABLE q (id INTEGER PRIMARY KEY, n TEXT)")
  brass_watch_table("q")
  shiny::testServer(function(input, output, session) {
    live <- brass_live("q", interval = 0.02, session = session)
    rows <- brass_live_query("SELECT COUNT(*) AS n FROM q", tables = "q", debounce_ms = 0, session = session)
    output$n <- shiny::renderText(rows()$n)
  }, {
    expect_equal(output$n, "0")
    brass_execute("INSERT INTO q (n) VALUES ('a')")
    t_end <- Sys.time() + 3
    while (output$n == "0" && Sys.time() < t_end) { later::run_now(0.02); session$flushReact() }
    expect_equal(output$n, "1")
  })
})
