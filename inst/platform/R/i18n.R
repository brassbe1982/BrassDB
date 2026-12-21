# Languages of {{title}}. Every text a user reads is a key here, never typed
# into a module. Add a language: add its code to platform_languages and a
# column of texts below. The page direction (right to left for Arabic) and
# the built-in component labels follow the language on the frontier build.
platform_languages <- c("fr", "en")
platform_language_names <- c(fr = "Français", en = "English")

platform_texts <- list(
  nav_notes     = c(fr = "Notes", en = "Notes"),
  nav_reports   = c(fr = "Rapports", en = "Reports"),
  new_note      = c(fr = "Nouvelle note", en = "New note"),
  save          = c(fr = "Enregistrer", en = "Save"),
  latest_notes  = c(fr = "Dernières notes", en = "Latest notes"),
  col_note      = c(fr = "Note", en = "Note"),
  col_author    = c(fr = "Auteur", en = "Author"),
  col_when      = c(fr = "Date et heure", en = "Date and time"),
  notes_per_day = c(fr = "Notes par jour", en = "Notes per day"),
  col_day       = c(fr = "Jour", en = "Day"),
  col_count     = c(fr = "Notes", en = "Notes"),
  live_data     = c(fr = "Données en direct", en = "Live data"),
  data_as_of    = c(fr = "Données d'il y a %s min", en = "Data as of %s min ago"),
  export        = c(fr = "Export", en = "Export"),
  export_all    = c(fr = "Exporter toutes les notes vers Excel", en = "Export all notes to Excel"),
  preparing     = c(fr = "Préparation du fichier...", en = "Preparing the file..."),
  download      = c(fr = "Télécharger %s", en = "Download %s"),
  language      = c(fr = "Langue", en = "Language"),
  nav_ask       = c(fr = "Interroger les données", en = "Ask the data"),
  ask_title     = c(fr = "Assistant", en = "Assistant"),
  ask_sql       = c(fr = "Requête SQL utilisée", en = "SQL query used"),
  ask_all_rows  = c(fr = "Toutes les lignes", en = "All rows"),
  nav_users     = c(fr = "Utilisateurs", en = "Users"),
  nav_audit     = c(fr = "Journal d'audit", en = "Audit log"),
  nav_retention = c(fr = "Conservation", en = "Retention"),
  nav_cockpit   = c(fr = "Exploitation", en = "Operations"),
  sign_out      = c(fr = "Se déconnecter", en = "Sign out"),
  no_sign_in    = c(fr = "Aucune connexion n'est configurée sur ce serveur : installez BrassDB.enterprise ou un proxy qui identifie les utilisateurs (PLATFORM_TRUSTED_USER_HEADER).",
                    en = "No sign-in is set up on this server: install BrassDB.enterprise, or a proxy that signs users in (PLATFORM_TRUSTED_USER_HEADER).")
)

# The text of `key` in `lang`; `...` fills %s places.
tr <- function(key, lang, ...) {
  x <- platform_texts[[key]]
  if (is.null(x)) stop("No text with the key '", key, "' in R/i18n.R")
  txt <- if (lang %in% names(x)) x[[lang]] else x[[platform_languages[1]]]
  if (...length()) sprintf(txt, ...) else txt
}

# The language of a visit: ?lang= in the address, then the visitor's earlier
# choice (cookie), then the browser's languages, then PLATFORM_LANG or the
# first language above.
platform_lang <- function(req, query = req$QUERY_STRING) {
  pick <- function(x) { x <- tolower(sub("[-_].*$", "", x)); x <- x[x %in% platform_languages]; if (length(x)) x[1] }
  q <- tryCatch(shiny::parseQueryString(query %||% "")$lang, error = function(e) NULL)
  cookie <- regmatches(req$HTTP_COOKIE %||% "", regexpr("(?<=platform_lang=)[A-Za-z-]+", req$HTTP_COOKIE %||% "", perl = TRUE))
  browser <- trimws(sub(";.*$", "", strsplit(req$HTTP_ACCEPT_LANGUAGE %||% "", ",")[[1]]))
  pick(q) %||% pick(cookie) %||% pick(browser) %||% pick(Sys.getenv("PLATFORM_LANG")) %||% platform_languages[1]
}

# The language of a session, the same one its page was built in.
platform_session_lang <- function(session) {
  lang <- platform_lang(session$request, query = shiny::isolate(session$clientData$url_search))
  if (platform_frontier) session$userData$bslib_lang <- lang   # built-in labels of components made later
  lang
}

# Links to the other languages, shown in the page header.
platform_lang_links <- function(lang) {
  others <- setdiff(platform_languages, lang)
  tags$nav(`aria-label` = tr("language", lang), class = "d-flex gap-2",
           lapply(others, function(l) tags$a(href = paste0("?lang=", l), lang = l, hreflang = l,
                                             class = "btn btn-sm btn-outline-secondary", platform_language_names[[l]])))
}
