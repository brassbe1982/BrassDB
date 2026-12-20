# Example reports: a table on DuckDB extracts when available (or the report
# pool), and an Excel export that runs as a background job.
reports_ui <- function(id, lang) {
  ns <- NS(id)
  layout_columns(
    card(card_header(tr("notes_per_day", lang)), tableOutput(ns("per_day")), textOutput(ns("fresh"))),
    card(card_header(tr("export", lang)), actionButton(ns("export"), tr("export_all", lang)),
         uiOutput(ns("download")))
  )
}

reports_server <- function(id, user, lang = platform_languages[1]) {
  moduleServer(id, function(input, output, session) {
    output$per_day <- renderTable({
      invalidateLater(60000)
      d <- notes_per_day()
      names(d) <- c(tr("col_day", lang), tr("col_count", lang))
      d
    })
    output$fresh <- renderText({
      invalidateLater(60000)
      f <- tryCatch(brass_analytics_freshness(), error = function(e) NULL)
      if (is.null(f) || !nrow(f) || is.na(f$age_s[1])) tr("live_data", lang) else tr("data_as_of", lang, round(f$age_s[1] / 60))
    })
    job <- reactiveVal(NULL)
    observeEvent(input$export, job(notes_export(user)))
    output$download <- renderUI({
      req(job())
      r <- brass_export_result(job())
      if (r$status != "done") { invalidateLater(2000); return(p(tr("preparing", lang))) }
      downloadLink(session$ns("file"), tr("download", lang, r$file))
    })
    output$file <- downloadHandler(
      filename = function() brass_export_result(job())$file,
      content = function(file) brass_with_actor(user, function() brass_document_get(brass_export_result(job())$document_id, dest = file))
    )
  })
}
