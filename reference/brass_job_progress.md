# Report a job's progress from its handler

Call it from inside a handler of
[`brass_job_worker()`](https://brassbe1982.github.io/BrassDB/reference/brass_job_worker.md)
as the work goes on, for example once per chunk of an import. It stores
how far the job is and when it was last heard of, and stops the job when
someone asked to cancel it
([`brass_job_cancel()`](https://brassbe1982.github.io/BrassDB/reference/brass_job_submit.md)):
the handler is left through an error of class `brassdb_job_cancelled`,
and the job ends as `cancelled`, not `failed`. Outside a job it does
nothing.

## Usage

``` r
brass_job_progress(fraction = NA_real_, message = NULL)
```

## Arguments

- fraction:

  How far the job is, from 0 to 1, or `NA`.

- message:

  A short text for the user, such as "1,200 of 5,000 rows".

## Value

`TRUE`, invisibly, while the job may go on.

## Examples

``` r
brass_pool(brass_config("sqlite", path = tempfile(fileext = ".db")))
brass_job_setup()
id <- brass_job_submit("count")
brass_job_worker(list(count = function(p, job) {
  for (i in 1:4) brass_job_progress(i / 4, sprintf("step %d of 4", i))
  "done"
}), max_jobs = 1, idle_exit = 0)
brass_job_status(id)[, c("status", "progress", "progress_message")]
#>   status progress progress_message
#> 1   done        1      step 4 of 4
brass_close()
```
