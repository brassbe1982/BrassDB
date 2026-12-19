# Split a SQL script into statements on ";" outside string literals, quoted
# identifiers, comments and PostgreSQL dollar-quoted bodies ($$ ... $$,
# $tag$ ... $tag$). Empty statements are dropped.
split_sql <- function(sql) {
  chars <- strsplit(sql, "", fixed = TRUE)[[1]]
  n <- length(chars)
  out <- character()
  start <- 1L
  i <- 1L
  state <- "code"
  dollar_tag <- ""
  while (i <= n) {
    ch <- chars[i]
    nxt <- if (i < n) chars[i + 1] else ""
    if (state == "code") {
      if (ch == "'") state <- "single"
      else if (ch == '"') state <- "double"
      else if (ch == "-" && nxt == "-") state <- "line"
      else if (ch == "/" && nxt == "*") { state <- "block"; i <- i + 1L }
      else if (ch == "$") {
        rest <- paste(chars[i:min(n, i + 63L)], collapse = "")
        m <- regmatches(rest, regexpr("^\\$[A-Za-z_]*\\$", rest))
        if (length(m)) { state <- "dollar"; dollar_tag <- m; i <- i + nchar(m) - 1L }
      } else if (ch == ";") {
        out <- c(out, paste(chars[start:i], collapse = ""))
        start <- i + 1L
      }
    } else if (state == "single" && ch == "'") state <- "code"
    else if (state == "double" && ch == '"') state <- "code"
    else if (state == "line" && ch == "\n") state <- "code"
    else if (state == "block" && ch == "*" && nxt == "/") { state <- "code"; i <- i + 1L }
    else if (state == "dollar" && ch == "$") {
      k <- nchar(dollar_tag)
      if (i + k - 1L <= n && paste(chars[i:(i + k - 1L)], collapse = "") == dollar_tag) {
        state <- "code"; i <- i + k - 1L
      }
    }
    i <- i + 1L
  }
  if (start <= n) out <- c(out, paste(chars[start:n], collapse = ""))
  out <- trimws(out)
  # drop statements that are only comments or a lone ";"
  body <- trimws(gsub("--[^\n]*", "", gsub("/\\*.*?\\*/", "", out, perl = TRUE)))
  out[nzchar(body) & body != ";"]
}
