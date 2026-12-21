# Separate connection budgets for interactive, report and job work

A heavy report should never take the connection a payment is waiting
for. `brass_workload_pools()` opens one pool per workload from the same
configuration: the interactive pool under `name`, and the others under
`"<name>@<workload>"` (for example `"default@report"`), each with its
own `pool_max` and statement timeout. Code inside
`brass_with_workload()` then runs on that workload's pool without
changing a single `brass_*()` call: `pool = "default"` resolves to
`"default@report"`.

## Usage

``` r
brass_workload_pools(
  config,
  budgets = c(interactive = 8L, report = 3L, job = 2L),
  timeouts_ms = c(report = 120000L, job = 600000L),
  name = "default",
  replace = FALSE
)

brass_with_workload(workload, code)
```

## Arguments

- config:

  A
  [`brass_config()`](https://brassbe1982.github.io/BrassDB/reference/brass_config.md)
  object; its `pool_max` is ignored in favour of `budgets`.

- budgets:

  Named integer vector: connections per workload in this R process. Must
  include `interactive`. See
  [`brass_pool_budget()`](https://brassbe1982.github.io/BrassDB/reference/brass_pool_budget.md).

- timeouts_ms:

  Named vector of statement timeouts per workload (PostgreSQL).
  Workloads not named keep the config's timeout.

- name:

  Base pool name.

- replace:

  Passed to
  [`brass_pool()`](https://brassbe1982.github.io/BrassDB/reference/brass_pool.md).

- workload:

  The workload to run `code` under, such as `"report"`.

- code:

  A function with no arguments.

## Value

The pool names, invisibly.

`brass_with_workload()`: the value of `code`.

## Details

A transaction already open on the interactive pool keeps its connection:
the routing applies to work that starts inside `brass_with_workload()`.

## Examples

``` r
cfg <- brass_config("sqlite", path = tempfile(fileext = ".db"))
brass_workload_pools(cfg, budgets = c(interactive = 4, report = 2))
brass_with_workload("report", function() brass_query("SELECT 1 AS one"))
#>   one
#> 1   1
brass_close(NULL)
```
