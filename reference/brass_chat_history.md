# The record of what the assistant ran

The record of what the assistant ran

## Usage

``` r
brass_chat_history(
  since = NULL,
  username = NULL,
  status = NULL,
  limit = 500L,
  pool = "default"
)
```

## Arguments

- since:

  Only statements at or after this time (`POSIXct` or text).

- username:

  Only this user's statements.

- status:

  `"ok"`, `"refused"` or `"error"`.

- limit:

  Most rows, newest first.

- pool:

  Pool name.

## Value

A data frame from `brass_chat_log`.

## Examples

``` r
brass_pool(brass_config("sqlite", path = tempfile(fileext = ".db")))
brass_chat_setup()
brass_chat_history()
#>  [1] id            at            username      clinic_id     session      
#>  [6] question      kind          table_name    sql_text      engine       
#> [11] rows_returned ms            status        message      
#> <0 rows> (or 0-length row.names)
brass_close()
```
