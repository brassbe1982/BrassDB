# {{title}}: a BRASS platform on BrassDB {{brassdb_version}}.
# Run locally: shiny::runApp(). On a server: from its pack (deploy/pack.R).
library(shiny)
library(bslib)
library(BrassDB)
for (f in list.files("R", pattern = "\\.R$", full.names = TRUE)) source(f, local = TRUE)

platform_start()   # R/db.R: pools, migrations in development, document and analytics settings

# The page is built once per language and then served from memory
# (R/theme.R, platform_ui): many people opening the app at the same moment do
# not wait for one R process to build the same page again and again.
ui <- platform_ui(function(lang) platform_page(
  title = "{{title}}", lang = lang,
  nav_panel(tr("nav_notes", lang), notes_ui("notes", lang), value = "notes", icon = platform_icon("journal-text")),
  nav_panel(tr("nav_reports", lang), reports_ui("reports", lang), value = "reports", icon = platform_icon("bar-chart")),
  if (platform_assistant) nav_panel(tr("nav_ask", lang), ask_ui("ask", lang), value = "ask", icon = platform_icon("chat-dots"))
))

server <- function(input, output, session) {
  lang <- platform_session_lang(session)   # R/i18n.R
  user <- platform_user(session)           # R/access.R: replace with your sign-in
  notes_server("notes", user, lang)
  reports_server("reports", user, lang)
  if (platform_assistant) ask_server("ask", user, lang)   # R/mod_ask.R
}

shinyApp(ui, server)
