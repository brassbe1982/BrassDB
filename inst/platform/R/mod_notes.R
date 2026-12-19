# Example module: a list that refreshes itself when anyone, in any R process,
# adds a note; writes go through one transaction with their audit row and an
# outbox event. Replace with the platform's own modules.
notes_ui <- function(id) {
  ns <- NS(id)
  layout_sidebar(
    sidebar = sidebar(
      textAreaInput(ns("text"), "New note"),
      actionButton(ns("add"), "Save", class = "btn-primary")
    ),
    card(card_header("Latest notes"), tableOutput(ns("list")))
  )
}

notes_server <- function(id, user) {
  moduleServer(id, function(input, output, session) {
    notes <- brass_live_query("SELECT id, body, created_by, created_at FROM notes ORDER BY id DESC LIMIT 50",
                              tables = "notes")
    output$list <- renderTable(notes())
    observeEvent(input$add, {
      req(nzchar(trimws(input$text)))
      brass_with_actor(user, function() brass_transaction(function() {
        id <- brass_insert("notes", list(body = input$text, created_by = user$username,
                                         created_at = format(Sys.time(), "%Y-%m-%d %H:%M:%S"),
                                         updated_at = format(Sys.time(), "%Y-%m-%d %H:%M:%S")))
        brass_audit("note_added", "notes", record_id = id, record_type = "note")
        brass_emit("note.added", list(id = id))
      }))
      updateTextAreaInput(session, "text", value = "")
    })
  })
}
