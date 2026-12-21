# Live data and analytics

BrassDB 0.8.0 adds three things a Shiny platform needs beyond storing
and reading rows: events that leave the database only when a transaction
commits, screens that refresh themselves when another user changes data,
and dashboards that run on a column store instead of the live database.

## 1. The outbox: side effects that follow a commit

An SMS, an email or a call to another system must happen only if the
payment it announces was saved.
[`brass_emit()`](https://brassbe1982.github.io/BrassDB/reference/brass_emit.md)
writes the event in the same transaction, so a rollback removes it.

``` r

brass_outbox_setup()
brass_transaction(function() {
  brass_execute("INSERT INTO payments (number, amount) VALUES (?, ?)", list(n, 5000))
  brass_emit("payment.created", list(number = n, amount = 5000), key = n)
})
```

A worker delivers events to handlers. Delivery is at least once: a
handler that fails is retried with backoff and, after `max_attempts`,
the event becomes a dead letter that
[`brass_outbox_status()`](https://brassbe1982.github.io/BrassDB/reference/brass_emit.md)
lists and
[`brass_outbox_retry()`](https://brassbe1982.github.io/BrassDB/reference/brass_emit.md)
sends again. Handlers must therefore be safe to run twice (use
`event$id` or `key` to skip a repeat).

``` r

handlers <- list(
  "payment.created" = function(payload, event) send_sms(payload),
  "extracts.refresh" = brass_analytics_handler()
)
brass_outbox_worker(handlers)   # in the job worker service
```

On PostgreSQL the worker sleeps on `LISTEN brass_outbox`, so an event is
picked up within milliseconds of the commit; on SQLite it polls. Several
workers can run at once: rows are claimed with `FOR UPDATE SKIP LOCKED`.

## 2. Live screens

[`brass_watch_table()`](https://brassbe1982.github.io/BrassDB/reference/brass_watch_table.md)
installs a trigger that announces every committed change to a table.
[`brass_live_query()`](https://brassbe1982.github.io/BrassDB/reference/brass_watch_table.md)
is a reactive that re-runs its query when that happens, in every R
process behind nginx, debounced so a burst of writes causes one refresh.

``` r

brass_watch_table("appointments")       # once, in a migration

server <- function(input, output, session) {
  queue <- brass_live_query(
    "SELECT * FROM appointments WHERE day = CURRENT_DATE ORDER BY slot",
    tables = "appointments")
  output$queue <- renderTable(queue())
}
```

[`brass_live()`](https://brassbe1982.github.io/BrassDB/reference/brass_watch_table.md)
gives the bare change counter for your own reactives,
[`brass_notify()`](https://brassbe1982.github.io/BrassDB/reference/brass_watch_table.md)
sends a named signal, and
[`brass_on_change()`](https://brassbe1982.github.io/BrassDB/reference/brass_watch_table.md)
calls a plain function outside Shiny. On PostgreSQL one listening
connection per R process serves all sessions; on SQLite a change table
is polled.

## 3. Analytics on DuckDB

Totals over months of payments are slow on the live database and slow
down the users who are writing.
[`brass_analytics_setup()`](https://brassbe1982.github.io/BrassDB/reference/brass_analytics_setup.md)
names the tables to copy into Parquet files;
[`brass_analytics_refresh()`](https://brassbe1982.github.io/BrassDB/reference/brass_analytics_setup.md)
copies them, in full the first time and then only new or changed rows
(by primary key and an `updated_at` column when the table has one). Each
file is replaced atomically, so readers never see half a table.

``` r

brass_analytics_setup("/srv/caims/extracts", tables = c("payments", "invoices"))
brass_analytics_refresh()               # nightly job, or after each event

brass_analytics("
  SELECT clinic_id, date_trunc('month', paid_at) AS month, SUM(amount) AS revenue
  FROM payments GROUP BY 1, 2 ORDER BY 2")
```

[`brass_analytics()`](https://brassbe1982.github.io/BrassDB/reference/brass_analytics_setup.md)
runs DuckDB SQL over the extracts. It keeps clinic scoping: unless
`all_clinics = TRUE`, rows are filtered to the clinic set by
[`brass_with_clinic()`](https://brassbe1982.github.io/BrassDB/reference/brass_with_clinic.md).
If the extracts are missing it falls back to the report workload pool on
PostgreSQL (`fallback = TRUE`).
[`brass_analytics_freshness()`](https://brassbe1982.github.io/BrassDB/reference/brass_analytics_setup.md)
tells a dashboard how old each extract is.

To keep extracts fresh during the day, emit `"extracts.refresh"` from
the transactions that matter and give the worker
[`brass_analytics_handler()`](https://brassbe1982.github.io/BrassDB/reference/brass_analytics_setup.md).

## What it measured

On 1 million payments, monthly revenue by clinic took 379 ms on
PostgreSQL and 27 ms on DuckDB; counting distinct accounts 543 ms
against 50 ms. On 5 million rows: 1.8 s against 124 ms. A full extract
of 5 million rows took 6.4 s, an incremental one 0.8 s.

The bigger gain is for the users who are not looking at dashboards. With
300 users on four app processes (searches, payments, and one dashboard
in twenty actions over 2 million payments), their p95 response time was
53 ms with no dashboards, 9.8 s with dashboards on PostgreSQL, 0.5 s
with dashboards on DuckDB, and 51 ms with DuckDB and its result cache,
which is on by default. A dashboard query still blocks its R process
while it runs, so the cache is what lets many users open the same
dashboard.

A change committed in one process reached a listener in another in 13 ms
at the median (21 ms p95) with `interval = 0.02`, and 53 ms (97 ms p95)
with the default `interval = 0.1`. See `bench/` in the source for
scripts and results.
