# Is the assistant ready?

Used by
[`brass_doctor()`](https://brassbe1982.github.io/BrassDB/reference/brass_doctor.md).
It does not call the model (that costs money and needs the network);
`brass_chat_ping()` does, once.

## Usage

``` r
brass_chat_status(pool = "default")

brass_chat_ping(client = NULL)
```

## Arguments

- pool:

  Pool name.

- client:

  The model setting, as for
  [`brass_chat_client()`](https://brassbe1982.github.io/BrassDB/reference/brass_chat_client.md).

## Value

`brass_chat_status()`: a list with `status` (`ok`, `warn`, `fail`),
`detail`, `client`, `credential` (present or not), `role` and the last
24 hours' counts of statements by outcome.

`brass_chat_ping()`: `TRUE` when the model answered, with the reply time
in `attr(, "ms")`; otherwise `FALSE` with the error in
`attr(, "error")`.

## Examples

``` r
brass_pool(brass_config("sqlite", path = tempfile(fileext = ".db")))
brass_chat_status()
#> $status
#> [1] "fail"
#> 
#> $detail
#> [1] "model posit (Posit AI free trial: sign in once in a browser); 0 statements in 24 h (0 refused, 0 failed); no brass_chat_log table (brass_chat_setup())"
#> 
#> $client
#> [1] "posit"
#> 
#> $credential
#> [1] NA
#> 
#> $role
#> NULL
#> 
#> $ok
#> [1] 0
#> 
#> $refused
#> [1] 0
#> 
#> $errors
#> [1] 0
#> 
if (interactive()) brass_chat_ping()
brass_close()
```
