# Create the outbox table

Run it in a migration as the owner, like
[`brass_job_setup()`](https://brassbe1982.github.io/BrassDB/reference/brass_job_setup.md).

## Usage

``` r
brass_outbox_setup(pool = "default")
```

## Arguments

- pool:

  Pool name.

## Value

`TRUE`, invisibly.

## Examples

``` r
brass_pool(brass_config("sqlite", path = tempfile(fileext = ".db")))
brass_outbox_setup()
brass_transaction(function() brass_emit("note.created", list(id = 1)))
#> [1] 1
brass_query("SELECT topic FROM brass_outbox")
#>          topic
#> 1 note.created
brass_close()
```
