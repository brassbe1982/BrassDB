# Create the jobs table

Create the jobs table

## Usage

``` r
brass_job_setup(pool = "default")
```

## Arguments

- pool:

  Pool name.

## Value

`TRUE`, invisibly.

## Examples

``` r
brass_pool(brass_config("sqlite", path = tempfile(fileext = ".db")))
brass_job_setup()
brass_close()
```
