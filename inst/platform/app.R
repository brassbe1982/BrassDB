# {{title}}: a BRASS platform on BrassDB {{brassdb_version}}.
# Run locally: shiny::runApp(). On a server: from its pack (deploy/pack.R).
library(shiny)
library(bslib)
library(BrassDB)
for (f in list.files("R", pattern = "\\.R$", full.names = TRUE)) source(f, local = TRUE)

platform_start()   # R/db.R: pools, migrations in development, document and analytics settings

ui <- page_navbar(
  title = "{{title}}",
  theme = bs_theme(version = 5),
  nav_panel("Notes", notes_ui("notes")),
  nav_panel("Reports", reports_ui("reports"))
)

server <- function(input, output, session) {
  user <- platform_user(session)   # replace with your login (R/db.R)
  notes_server("notes", user)
  reports_server("reports", user)
}

shinyApp(ui, server)
