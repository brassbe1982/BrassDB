# Background jobs

Long work (a yearly report, an export, a bulk import) should not run
inside a 'shiny' session, where it blocks every user of that R process.
The app queues a job with `brass_job_submit()`; a separate R process
runs
[`brass_job_worker()`](https://brassbe1982.github.io/BrassDB/reference/brass_job_worker.md),
picks jobs up one at a time and stores the result. The app polls
`brass_job_status()` (for example from `invalidateLater()`) and reads
`brass_job_result()`.

## Usage

``` r
brass_job_submit(
  type,
  payload = list(),
  priority = 0L,
  max_attempts = 3L,
  run_after = Sys.time(),
  pool = "default"
)

brass_job_status(id, pool = "default")

brass_job_result(id, pool = "default")

brass_job_cancel(id, pool = "default")
```

## Arguments

- type:

  Job type, the name of a handler given to
  [`brass_job_worker()`](https://brassbe1982.github.io/BrassDB/reference/brass_job_worker.md).

- payload:

  A list, stored as JSON.

- priority:

  Higher runs first.

- max_attempts:

  Attempts before the job is `failed`.

- run_after:

  Earliest start, a `POSIXct` (now by default).

- pool:

  Pool name.

- id:

  Job id.

## Value

`brass_job_submit()`: the job id.

`brass_job_status()`: a one-row data frame (`id`, `type`, `status`
(`queued`, `running`, `done`, `failed` or `cancelled`), `attempts`,
`error`, times, `progress` (0 to 1, or `NA`), `progress_message`,
`heartbeat_at` and `cancel_requested`), zero rows if unknown.

`brass_job_result()`: the handler's value read back from JSON, or `NULL`
while the job is not done.

`brass_job_cancel()`: `TRUE` if a queued job was cancelled or a running
one was asked to stop; `FALSE` if the job is already over.

## Details

Jobs live in table `brass_jobs`
([`brass_job_setup()`](https://brassbe1982.github.io/BrassDB/reference/brass_job_setup.md)).
Payloads and results are JSON. On PostgreSQL several workers can run at
once: each job is claimed with `FOR UPDATE SKIP LOCKED`, so no job runs
twice. On SQLite the claim runs in a `BEGIN IMMEDIATE` transaction.

A failed job is retried after `retry_after` seconds until
`max_attempts`; then it is `failed` with the error message. A job whose
worker died is put back in the queue by
[`brass_job_recover()`](https://brassbe1982.github.io/BrassDB/reference/brass_job_worker.md),
which the worker also runs; a job that is only slow is left alone (see
there).

A long handler reports how far it is with
[`brass_job_progress()`](https://brassbe1982.github.io/BrassDB/reference/brass_job_progress.md),
which the app reads in `brass_job_status()`. `brass_job_cancel()` stops
a queued job at once and asks a running one to stop: its next
[`brass_job_progress()`](https://brassbe1982.github.io/BrassDB/reference/brass_job_progress.md)
call ends it as `cancelled`.

## Examples

``` r
brass_pool(brass_config("sqlite", path = tempfile(fileext = ".db")))
brass_job_setup()
id <- brass_job_submit("sum", list(x = 1:3))
brass_job_worker(list(sum = function(p, job) sum(unlist(p$x))), max_jobs = 1, idle_exit = 0)
brass_job_status(id)$status
#> [1] "done"
brass_job_result(id)
#> [1] 6
brass_close()
```
