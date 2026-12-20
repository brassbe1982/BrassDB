# Example module: a list that refreshes itself when anyone, in any R process,
# adds a note. The module shows and collects; the rules are in R/svc_notes.R.
# Replace with the platform's own modules.
notes_ui <- function(id, lang) {
  ns <- NS(id)
  layout_sidebar(
    sidebar = sidebar(
      textAreaInput(ns("text"), tr("new_note", lang)),
      actionButton(ns("add"), tr("save", lang), class = "btn-primary")
    ),
    card(card_header(tr("latest_notes", lang)), tableOutput(ns("list")))
  )
}

notes_server <- function(id, user, lang = platform_languages[1]) {
  moduleServer(id, function(input, output, session) {
    notes <- brass_live_query(notes_latest_sql, tables = "notes")
    output$list <- renderTable({
      d <- notes()
      out <- data.frame(d$body, d$created_by, platform_show_time(d$created_at), stringsAsFactors = FALSE)
      names(out) <- c(tr("col_note", lang), tr("col_author", lang), tr("col_when", lang))
      out
    })
    observeEvent(input$add, {
      req(nzchar(trimws(input$text)))
      notes_add(user, input$text)
      updateTextAreaInput(session, "text", value = "")
    })
  })
}
