# Create the document table

Create the document table

## Usage

``` r
brass_document_setup(pool = "default")
```

## Arguments

- pool:

  Pool name.

## Value

`TRUE`, invisibly.

## Examples

``` r
brass_pool(brass_config("sqlite", path = tempfile(fileext = ".db")))
brass_document_setup()
brass_query("SELECT COUNT(*) AS n FROM brass_documents")
#>   n
#> 1 0
brass_close()
```
