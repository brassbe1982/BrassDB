# "Ask the data": questions in plain words, answered with read-only SQL on
# the tables listed below (BrassDB's brass_chat(), built on querychat).
#
# Off until you switch it on: PLATFORM_ASSISTANT=on in .Renviron (or the
# pack's env file), with the querychat package installed. The model is
# BRASSDB_CHAT_CLIENT, by default Posit AI's free trial ("posit"); paid
# providers and local models: BrassDB::brass_chat_providers().
#
# With privacy on (the default) the model sees the structure of the tables
# and the question, never the rows; the result shows on screen only.
platform_assistant <- requireNamespace("querychat", quietly = TRUE) &&
  identical(tolower(Sys.getenv("PLATFORM_ASSISTANT", "off")), "on")
platform_ask_tables <- c("notes")

# One assistant per language, made once at start-up.
ask_objects <- new.env(parent = emptyenv())
ask_object <- function(lang) {
  if (is.null(ask_objects[[lang]])) {
    dict <- if (file.exists("assistant/dictionary.yml")) "assistant/dictionary.yml"
    greeting <- if (file.exists(sprintf("assistant/greeting.%s.md", lang))) sprintf("assistant/greeting.%s.md", lang)
    ask_objects[[lang]] <- brass_chat(platform_ask_tables, language = lang, data_dict = dict, greeting = greeting, id = "chat")
  }
  ask_objects[[lang]]
}

ask_ui <- function(id, lang) {
  ns <- NS(id)
  qc <- ask_object(lang)
  layout_sidebar(
    sidebar = sidebar(width = 400, title = tr("ask_title", lang),
                      qc$ui(id = ns("chat"), allow_attachments = FALSE)),
    card(full_screen = TRUE, card_header(textOutput(ns("title"), inline = TRUE)),
         tableOutput(ns("table")),
         card_footer(tags$details(tags$summary(tr("ask_sql", lang)), verbatimTextOutput(ns("sql"))))))
}

ask_server <- function(id, user, lang = platform_languages[1]) {
  moduleServer(id, function(input, output, session) {
    vals <- brass_chat_server(ask_object(lang), actor = user, id = "chat")
    output$title <- renderText(vals$title() %||% tr("ask_all_rows", lang))
    output$table <- renderTable(utils::head(vals$df(), 200))
    output$sql <- renderText(vals$sql() %||% "")
  })
}
