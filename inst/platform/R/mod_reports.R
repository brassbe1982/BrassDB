# Example reports: a dashboard on DuckDB extracts when available (or the
# report pool), and an Excel export that runs as a background job.
reports_ui <- function(id) {
  ns <- NS(id)
  layout_columns(
    card(card_header("Notes per day"), tableOutput(ns("per_day")), textOutput(ns("fresh"))),
    card(card_header("Export"), actionButton(ns("export"), "Export all notes to Excel"),
         uiOutput(ns("download")))
  )
}

reports_server <- function(id, user) {
  moduleServer(id, function(input, output, session) {
    output$per_day <- renderTable({
      invalidateLater(60000)
      brass_analytics("SELECT substr(created_at, 1, 10) AS day, COUNT(*) AS notes FROM notes GROUP BY 1 ORDER BY 1 DESC LIMIT 14")
    })
    output$fresh <- renderText({
      invalidateLater(60000)
      f <- tryCatch(brass_analytics_freshness(), error = function(e) NULL)
      if (is.null(f) || !nrow(f) || is.na(f$age_s[1])) "Live data" else sprintf("Data as of %s min ago", round(f$age_s[1] / 60))
    })
    job <- reactiveVal(NULL)
    observeEvent(input$export, {
      fmt <- if (requireNamespace("writexl", quietly = TRUE)) "xlsx" else "csv"
      job(brass_with_actor(user, function() brass_export("SELECT * FROM notes ORDER BY id", format = fmt, name = "notes")))
    })
    output$download <- renderUI({
      req(job())
      r <- brass_export_result(job())
      if (r$status != "done") { invalidateLater(2000); return(p("Preparing the file...")) }
      downloadLink(session$ns("file"), paste("Download", r$file))
    })
    output$file <- downloadHandler(
      filename = function() brass_export_result(job())$file,
      content = function(file) brass_with_actor(user, function() brass_document_get(brass_export_result(job())$document_id, dest = file))
    )
  })
}
