# Live data: refresh screens when the data changes, in every R process

A queue screen, a ward board or a cashier dashboard usually polls the
database every few seconds. With `brass_live()` it refreshes the moment
another user commits a change, in whichever R process that user is
served by, and does no work in between.

## Usage

``` r
brass_watch_table(table, pool = "default")

brass_notify(channel, pool = "default")

brass_on_change(channels, callback, interval = 0.1, pool = "default")

brass_live(
  channels,
  interval = 0.1,
  pool = "default",
  session = shiny::getDefaultReactiveDomain()
)

brass_live_query(
  sql,
  params = NULL,
  tables,
  debounce_ms = 200,
  pool = "default",
  session = shiny::getDefaultReactiveDomain()
)
```

## Arguments

- table:

  Table to watch.

- pool:

  Pool name.

- channel:

  Channel name: a table's is `brass_t_<table>` (lower case); any other
  name of letters, digits and `_` works for `brass_notify()`.

- channels:

  Channel names or watched table names (a table name is turned into its
  channel).

- callback:

  A function called with the channel name on each change.

- interval:

  Seconds between checks.

- session:

  The Shiny session; the subscription ends with it.

- sql, params:

  A query and its parameters, as for
  [`brass_query()`](https://brassbe1982.github.io/BrassDB/reference/brass_query.md).

- tables:

  Watched tables (or channels) whose changes re-run the query.

- debounce_ms:

  Wait this long after a change before re-running, so a burst of commits
  costs one query.

## Value

`brass_watch_table()`: the channel name, invisibly.

`brass_notify()`: `TRUE`, invisibly.

`brass_on_change()`: a function with no arguments that stops listening.

`brass_live()`: a Shiny reactive returning a change counter.

`brass_live_query()`: a Shiny reactive returning the query's data frame.

## Details

- `brass_watch_table()` (in a migration, as the table owner) makes a
  table announce its changes: on PostgreSQL a statement trigger sends
  `NOTIFY brass_t_<table>` at commit; on SQLite row triggers bump a
  version in `brass_changes`.

- `brass_notify()` announces a change by hand, for example after a batch
  of updates (inside a transaction it is sent at commit).

- `brass_live()` returns a Shiny reactive that changes value each time
  one of its channels is announced. Use it inside `reactive()` or
  `render*()` to re-run them; `brass_live_query()` wraps the usual case.

- `brass_on_change()` is the same without Shiny: it calls a function.

Each R process keeps one listening connection to PostgreSQL, outside the
pools, and checks it on the main `later` loop (every `interval` seconds,
0.1 by default), which Shiny runs. On SQLite it reads `brass_changes`
every `interval` seconds instead. Notifications carry no data: screens
re-run their own queries, so clinic scoping and permissions still apply.

## Examples

``` r
brass_pool(brass_config("sqlite", path = tempfile(fileext = ".db")))
brass_execute("CREATE TABLE queue (id INTEGER PRIMARY KEY, name TEXT)")
#> [1] 0
brass_watch_table("queue")
seen <- 0
stop_it <- brass_on_change("brass_t_queue", function(ch) seen <<- seen + 1, interval = 0.05)
brass_execute("INSERT INTO queue (name) VALUES ('A')")
#> [1] 2
for (i in 1:10) later::run_now(0.05)
seen
#> [1] 1
stop_it()
brass_close()
```
