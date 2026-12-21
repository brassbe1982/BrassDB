# Theme and page shell of {{title}}.
#
# With BRASS's bslib frontier build the platform uses the frontier theme from
# _brand.yml, the app shell with its navigation rail, dark mode, sprite icons
# and a strict content security policy. With bslib from CRAN it falls back to
# a plain Bootstrap 5 navbar page, so the platform still runs for a first look;
# release only on the frontier build.
platform_frontier <- exists("bs_theme_frontier", envir = asNamespace("bslib"), inherits = FALSE) &&
  exists("page_app_shell", envir = asNamespace("bslib"), inherits = FALSE)

if (platform_frontier) options(bslib.strict_csp = TRUE, bslib.icons = "sprite")

# Colors, fonts, density and radius live in _brand.yml, not here.
# lean = TRUE leaves out Bootstrap modules few pages need (carousel,
# offcanvas, placeholders, list group, pagination, breadcrumb): the stylesheet
# is about a third smaller. When a page uses one of them, list it here, for
# example lean = c("pagination", "breadcrumb"), and run precompile.R again.
app_theme <- if (platform_frontier) {
  bslib::bs_theme_frontier(brand = "_brand.yml", lean = TRUE)
} else {
  bslib::bs_theme(version = 5)
}

platform_icon <- function(name) if (platform_frontier) tryCatch(bslib::frontier_icon(name), error = function(e) NULL) else NULL

# The sign-in screen covers the page until someone has signed in (R/access.R).
app_theme <- bslib::bs_add_rules(app_theme, "
.platform-gate { position: fixed; inset: 0; z-index: 2000; overflow-y: auto; padding: 4rem 1rem;
                 background: var(--bs-body-bg); }
.platform-gate .brass-login { max-width: 26rem; margin: 0 auto; }")

platform_page <- function(..., title, lang, account = NULL, gate = NULL) {
  switcher <- platform_lang_links(lang)   # R/i18n.R
  page <- if (platform_frontier) {
    bslib::page_app_shell(
      ..., title = title, id = "nav", theme = app_theme, lang = lang,
      header = tagList(account, switcher, bslib::input_dark_mode(id = "color_mode", persist = TRUE)))
  } else {
    bslib::page_navbar(..., title = title, id = "nav", theme = app_theme, lang = lang,
                       bslib::nav_spacer(), if (!is.null(account)) bslib::nav_item(account), bslib::nav_item(switcher))
  }
  if (is.null(gate)) page else tagList(gate, page)
}

# The UI function Shiny calls for every visit. It renders the page of each
# language once and afterwards answers from memory. Tests (shinytest2) and
# Shiny versions without the renderer get the page built per visit.
platform_ui <- function(build) {
  pages <- new.env(parent = emptyenv())
  render <- tryCatch(get("renderPage", envir = asNamespace("shiny")), error = function(e) NULL)
  function(req) {
    lang <- platform_lang(req)
    if (is.null(render) || isTRUE(shiny::getShinyOption("testmode", FALSE)) ||
        identical(Sys.getenv("PLATFORM_PAGE_CACHE"), "off")) return(build(lang))
    if (is.null(pages[[lang]])) pages[[lang]] <- render(build(lang), 0, FALSE)
    # behind the pack's nginx with TLS, the language cookie travels encrypted only
    secure <- if (identical(req$HTTP_X_FORWARDED_PROTO, "https")) "; Secure" else ""
    shiny::httpResponse(200, content = pages[[lang]], headers = list(
      "Cache-Control" = "no-cache",
      "Set-Cookie" = sprintf("platform_lang=%s; Path=/; Max-Age=31536000; SameSite=Lax%s", lang, secure)))
  }
}
