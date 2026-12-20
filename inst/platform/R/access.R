# Who is using {{title}}, and what they may open.

# Replace with the platform's sign-in. With BrassDB.enterprise:
# brass_login_ui() and brass_login_server() give the user, their roles and
# permissions; without it, a reverse proxy header or Posit Connect's
# session$user. Never ship this placeholder: it trusts whoever opens the page.
platform_user <- function(session) {
  list(username = session$user %||% Sys.getenv("USER", "dev"), roles = "staff")
}

# Document access rule: the author, and anyone with the "records" role, may
# read; only the author may delete. Adapt to the platform.
platform_document_access <- function(doc, actor, action) {
  if (is.null(actor)) return(FALSE)
  if (identical(actor$username, doc$created_by)) return(TRUE)
  action == "read" && "records" %in% actor$roles
}
