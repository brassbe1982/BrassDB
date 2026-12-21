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
# The page holds no data: every screen fills itself on the server, and only
# after sign-in (R/access.R).
ui <- platform_ui(function(lang) do.call(platform_page, c(list(
  title = "{{title}}", lang = lang,
  account = uiOutput("account", inline = TRUE),
  gate = div(id = "platform-gate", class = "platform-gate",
             if (platform_enterprise) BrassDB.enterprise::brass_login_ui("login", title = "{{title}}", lang = lang)
             else uiOutput("no_sign_in")),
  nav_panel(tr("nav_notes", lang), notes_ui("notes", lang), value = "notes", icon = platform_icon("journal-text")),
  nav_panel(tr("nav_reports", lang), reports_ui("reports", lang), value = "reports", icon = platform_icon("bar-chart")),
  if (platform_assistant) nav_panel(tr("nav_ask", lang), ask_ui("ask", lang), value = "ask", icon = platform_icon("chat-dots"))),
  platform_admin_panels(lang))))

server <- function(input, output, session) {
  lang <- platform_session_lang(session)   # R/i18n.R
  signed <- platform_sign_in(session, lang)  # R/access.R
  user <- signed$user                        # NULL until signed in
  output$no_sign_in <- renderUI(if (is.null(user())) div(class = "alert alert-danger", role = "alert", tr("no_sign_in", lang)))
  started <- FALSE
  observeEvent(user(), ignoreNULL = FALSE, {
    u <- user()
    if (is.null(u)) {
      if (started) session$reload()   # signed out, or the session ended: back to the sign-in screen
      return()
    }
    if (started) return()
    started <<- TRUE
    removeUI("#platform-gate", immediate = TRUE)
    output$account <- renderUI(tags$span(class = "d-inline-flex align-items-center gap-2",
      tags$span(class = "small", user()$display_name %||% user()$username),
      if (platform_enterprise) actionLink("sign_out", tr("sign_out", lang))))
    notes_server("notes", u, lang)
    reports_server("reports", u, lang)
    if (platform_assistant) ask_server("ask", u, lang)   # R/mod_ask.R
    platform_admin_servers(user, lang, session)          # R/access.R
  })
  observeEvent(input$sign_out, signed$sign_out())
}

shinyApp(ui, server)
