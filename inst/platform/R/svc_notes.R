# Business rules of the notes example. Service files (svc_*.R) are the only
# ones that read or write the database; modules call them. They run without
# Shiny, so they are tested directly.

# Times are stored in UTC, always, and shown in the platform's time zone.
platform_now <- function() format(Sys.time(), "%Y-%m-%d %H:%M:%S", tz = "UTC")
platform_time_zone <- function() Sys.getenv("PLATFORM_TZ", "Africa/Ouagadougou")
platform_show_time <- function(utc_text, tz = platform_time_zone()) {
  format(as.POSIXct(utc_text, tz = "UTC", format = "%Y-%m-%d %H:%M:%S"), "%Y-%m-%d %H:%M", tz = tz)
}

notes_latest_sql <- "SELECT id, body, created_by, created_at FROM notes ORDER BY id DESC LIMIT 50"

# One transaction: the note, its audit row and its outbox event commit together.
notes_add <- function(user, text) {
  text <- trimws(text)
  if (!nzchar(text)) stop("An empty note is not saved.")
  brass_with_actor(user, function() brass_transaction(function() {
    now <- platform_now()
    id <- brass_insert("notes", list(body = text, created_by = user$username, created_at = now, updated_at = now))
    brass_audit("note_added", "notes", record_id = id, record_type = "note")
    brass_emit("note.added", list(id = id))
    id
  }))
}

notes_per_day <- function() {
  brass_analytics("SELECT substr(created_at, 1, 10) AS day, COUNT(*) AS notes FROM notes GROUP BY 1 ORDER BY 1 DESC LIMIT 14")
}

notes_export <- function(user) {
  fmt <- if (requireNamespace("writexl", quietly = TRUE)) "xlsx" else "csv"
  brass_with_actor(user, function() brass_export("SELECT * FROM notes ORDER BY id", format = fmt, name = "notes"))
}
