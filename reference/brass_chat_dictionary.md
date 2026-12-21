# Draft a data dictionary for the assistant from the database

The model writes better SQL when it knows what each table and column
means. `brass_chat_dictionary()` drafts the dictionary 'querychat' reads
(the data-dict YAML format) from what the database already knows: column
types, primary keys, foreign keys (written as relationships, so the
model knows how to join), and on PostgreSQL the comments set with
`COMMENT ON`. It reads no row. Review the draft, write a description for
each table and the important columns, list the values of coded columns
(`values:`) and fill the glossary with the clinic's own words, then pass
the file to
[`brass_chat()`](https://brassbe1982.github.io/BrassDB/reference/brass_chat.md)
as `data_dict`.

## Usage

``` r
brass_chat_dictionary(tables, file = NULL, glossary = NULL, pool = "default")
```

## Arguments

- tables:

  Tables to describe.

- file:

  Where to write the YAML. `NULL` returns the list only.

- glossary:

  Named character vector of terms and their meaning.

- pool:

  Pool name.

## Value

The dictionary as a list, invisibly when written to `file`.

## Details

With `privacy = TRUE`, the values listed in the dictionary are the only
values the model ever sees, so list the codes it needs (statuses,
service names) there.

## Examples

``` r
brass_pool(brass_config("sqlite", path = tempfile(fileext = ".db")))
brass_execute("CREATE TABLE doctors (id INTEGER PRIMARY KEY, name TEXT)")
#> [1] 0
brass_execute("CREATE TABLE visits (id INTEGER PRIMARY KEY,
  doctor_id INTEGER REFERENCES doctors(id), day TEXT, fee REAL)")
#> [1] 0
str(brass_chat_dictionary(c("visits", "doctors"))$relationships)
#> List of 1
#>  $ :List of 3
#>   ..$ description: chr "Each visits row refers to one doctors row."
#>   ..$ cardinality: chr "many-to-one"
#>   ..$ join       : chr "visits.doctor_id = doctors.id"
brass_close()
```
