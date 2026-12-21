# Run background jobs

Runs in its own R process (a script started by the service manager, or
[`callr::r_bg()`](https://callr.r-lib.org/reference/r_bg.html) in
development). It claims the next due job, calls its handler as
`handler(payload, job)`, stores the value as JSON and goes on. The
handler runs with
[`brass_with_actor()`](https://brassbe1982.github.io/BrassDB/reference/brass_with_actor.md)
set to the job's creator, and on PostgreSQL under
[`brass_with_clinic()`](https://brassbe1982.github.io/BrassDB/reference/brass_with_clinic.md)'s
clinic when the job has one.

## Usage

``` r
brass_job_worker(
  handlers,
  poll = 1,
  max_jobs = Inf,
  idle_exit = Inf,
  worker = paste0(Sys.info()[["nodename"]], ":", Sys.getpid()),
  stale_minutes = 30,
  retry_after = 30,
  pool = "default"
)

brass_job_recover(stale_minutes = 30, pool = "default")
```

## Arguments

- handlers:

  A named list of functions, one per job type.

- poll:

  Seconds between looks at the queue when it is empty.

- max_jobs:

  Stop after this many jobs.

- idle_exit:

  Stop after this many seconds with nothing to do (`Inf`: never). `0`
  stops as soon as the queue is empty.

- worker:

  Name recorded on claimed jobs.

- stale_minutes:

  A `running` job not heard of for this long (since it started or since
  its last
  [`brass_job_progress()`](https://brassbe1982.github.io/BrassDB/reference/brass_job_progress.md))
  is looked at by `brass_job_recover()`: it goes back in the queue only
  if its worker is gone.

- retry_after:

  Seconds before a failed attempt is tried again.

- pool:

  Pool name.

## Value

The number of jobs run, invisibly.

`brass_job_recover()`: the number of jobs put back in the queue.

## Details

`brass_job_recover()` looks at `running` jobs not heard of for
`stale_minutes` and puts back in the queue only those whose worker is
gone, so a long report is never started a second time while it runs. On
PostgreSQL a worker holds a lock for each job it runs, which the server
releases when the worker's connection ends; on SQLite the worker's
process id is checked on the same computer.

## Examples

``` r
brass_pool(brass_config("sqlite", path = tempfile(fileext = ".db")))
brass_job_setup()
id <- brass_job_submit("add", list(a = 1, b = 2))
brass_job_worker(list(add = function(payload) payload$a + payload$b),
                 max_jobs = 1, idle_exit = 0)
brass_job_status(id)$status
#> [1] "queued"
brass_job_recover()
#> [1] 0
brass_close()
```
