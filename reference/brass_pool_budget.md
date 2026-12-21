# Size the connection pools of a multi-process deployment

Every R process has its own pools, so the connections a server needs are
the per-process budgets times the number of processes, plus the job
workers, plus what administrators and backups need. This turns the
server's `max_connections` into per-process budgets that cannot exceed
it.

## Usage

``` r
brass_pool_budget(
  app_processes,
  max_connections = 100L,
  reserved = 10L,
  job_workers = 1L,
  job_worker_pool = 2L,
  shares = c(interactive = 0.6, report = 0.25, job = 0.15),
  max_per_process = 12L
)
```

## Arguments

- app_processes:

  Number of R processes serving the app.

- max_connections:

  PostgreSQL `max_connections`.

- reserved:

  Connections kept free for administrators, backups, migrations and
  monitoring.

- job_workers:

  Number of background job worker processes; each gets `job_worker_pool`
  connections.

- job_worker_pool:

  Connections per job worker.

- shares:

  Share of each app process's budget per workload.

- max_per_process:

  Upper bound per process: more connections than CPU cores rarely helps,
  as one R process runs one query at a time per session callback.

## Value

A list with `per_process` (named integer budgets for
[`brass_workload_pools()`](https://brassbe1982.github.io/BrassDB/reference/brass_workload_pools.md)),
`total` (connections used at full load), `max_connections`, `headroom`,
and a one-line `summary`.

## Examples

``` r
brass_pool_budget(app_processes = 6, max_connections = 100)
#> $per_process
#> interactive      report         job 
#>           8           3           1 
#> 
#> $total
#> [1] 74
#> 
#> $max_connections
#> [1] 100
#> 
#> $headroom
#> [1] 26
#> 
#> $summary
#> [1] "6 app processes x (interactive 8, report 3, job 1) + 1 job workers x 2 = 74 of 100 connections; 26 left for admin and backups. Each process is capped at 12 on purpose: an R process runs one query at a time, so a larger pool would stay idle. For more capacity add app processes."
#> 
```
