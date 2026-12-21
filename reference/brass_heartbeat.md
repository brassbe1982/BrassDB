# Cross-process heartbeats and metrics

A multi-process deployment runs several R processes per app, each with
its own pools and in-memory
[`brass_metrics()`](https://brassbe1982.github.io/BrassDB/reference/brass_metrics.md).
`brass_heartbeat()` writes one row per process to the table
`brass_runtime`: who it is, when it was last alive, and a snapshot of
every pool's metrics. `brass_runtime_status()` reads them back for the
whole server, so one screen (or
[`brass_doctor()`](https://brassbe1982.github.io/BrassDB/reference/brass_doctor.md))
sees every process.

## Usage

``` r
brass_heartbeat(app, role = "app", port = NA_integer_, pool = "default")

brass_runtime_start(
  app,
  role = "app",
  port = NA_integer_,
  every = 30,
  pool = "default"
)

brass_runtime_status(app = NULL, stale_after = 90, pool = "default")

brass_runtime_prune(older_than_hours = 24, pool = "default")
```

## Arguments

- app:

  App name, for example `"caims"`.

- role:

  `"app"` for a Shiny process, `"worker"` for a job worker.

- port:

  The port the process listens on, if any.

- pool:

  Pool the heartbeat is written through.

- every:

  Seconds between heartbeats.

- stale_after:

  Seconds without a heartbeat after which a process counts as down.

- older_than_hours:

  Remove processes not seen for this many hours.

## Value

`brass_heartbeat()`: `TRUE` invisibly.

`brass_runtime_start()`: a function with no arguments that stops the
heartbeat.

`brass_runtime_status()`: one row per process, with `alive`,
`seconds_since`, and the summed `queries`, `errors`, `retries` and the
worst `query_ms_p95` and `checkout_wait_ms_p95` over its pools.

`brass_runtime_prune()`: rows removed.

## Details

`brass_runtime_start()` schedules the heartbeat every `every` seconds on
the main `later` loop, which Shiny runs; call it once at app start-up,
after the pools are open. It returns a function that stops it.

## Examples

``` r
brass_pool(brass_config("sqlite", path = tempfile(fileext = ".db")))
brass_heartbeat("demo")
brass_runtime_status()
#>           process_id  app role          host  pid port          started_at
#> 1 runnervmee2he:6341 demo  app runnervmee2he 6341   NA 2026-12-21 20:43:06
#>             last_seen brassdb_version seconds_since alive queries errors
#> 1 2026-12-21 20:43:06          0.12.5             1  TRUE       1      0
#>   retries query_ms_p95 checkout_wait_ms_p95 connections_taken
#> 1       0    0.8270741            0.5067468                 0
brass_runtime_prune()
#> [1] 0
brass_close()
```
