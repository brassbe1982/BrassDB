# Load-test app: a clinic-like workload on BrassDB. Each session searches
# patients, posts payments (gap-free receipt numbers, account balance) and
# now and then runs a report on the report workload pool.
library(shiny)
library(BrassDB)
if (!"default" %in% brass_pools()) {
  per <- as.integer(Sys.getenv("BRASSDB_POOL_MAX", "6"))
  brass_workload_pools(brass_config(sqlite_compat = TRUE, application_name = "loadtest"),
                       budgets = c(interactive = per, report = 2L))
  onStop(function() brass_close(NULL))
  # BRASS_REPORT=postgres|duckdb|none: where the dashboard query runs (mixed-load test)
  if (nzchar(Sys.getenv("BRASS_EXTRACTS"))) brass_analytics_setup(Sys.getenv("BRASS_EXTRACTS"), tables = "bench_payments", threads = 1)
}
report_mode <- Sys.getenv("BRASS_REPORT", "basic")
dashboard_sql <- "SELECT clinic_id, date_trunc('month', paid_at) AS month, SUM(amount) AS revenue, COUNT(DISTINCT account_id) AS accounts FROM bench_payments GROUP BY 1, 2"

ui <- fluidPage(textInput("q", "Search"), numericInput("pay", "Pay", 0), numericInput("report", "Report", 0),
                textOutput("search"), textOutput("paid"), textOutput("rep"))
server <- function(input, output, session) {
  output$search <- renderText({
    req(nzchar(input$q))
    r <- brass_query("SELECT COUNT(*) AS n FROM patients WHERE name LIKE ?", list(paste0(input$q, "%")))
    paste(input$q, r$n)
  })
  output$paid <- renderText({
    req(input$pay > 0)
    k <- brass_transaction(function() {
      n <- brass_next_number("receipt")
      acct <- sample.int(50L, 1L)
      brass_execute("INSERT INTO payments (number, account_id, amount, paid_at) VALUES (?, ?, ?, ?)",
                    list(n, acct, 1000, format(Sys.time(), "%Y-%m-%d %H:%M:%S")))
      brass_execute("UPDATE accounts SET balance = balance + 1000 WHERE id = ?", list(acct))
      brass_audit("payment", "payments", record_id = n)
      n
    })
    paste("receipt", k, input$pay)
  })
  output$rep <- renderText({
    req(input$report > 0)
    r <- switch(report_mode,
      postgres = brass_with_workload("report", function() brass_query(dashboard_sql)),
      duckdb = brass_analytics(dashboard_sql, all_clinics = TRUE, fallback = FALSE),
      none = data.frame(),
      brass_with_workload("report", function() brass_query(
        "SELECT substr(paid_at, 1, 10) AS day, COUNT(*) AS n, SUM(amount) AS total FROM payments GROUP BY 1 ORDER BY 1 DESC LIMIT 30")))
    paste("report", nrow(r), input$report)
  })
}
shinyApp(ui, server)
