# File types the document store accepts

Each extension is accepted only when the file's first bytes match it, so
a program renamed `.pdf` is refused.

## Usage

``` r
brass_document_types()
```

## Value

A data frame: `extension`, `mime_type`.

## Examples

``` r
brass_document_types()
#>    extension
#> 1        pdf
#> 2        png
#> 3        jpg
#> 4       jpeg
#> 5        gif
#> 6       webp
#> 7        tif
#> 8       tiff
#> 9        dcm
#> 10      docx
#> 11      xlsx
#> 12      pptx
#> 13       odt
#> 14       ods
#> 15       doc
#> 16       xls
#> 17       txt
#> 18       csv
#> 19   parquet
#>                                                                    mime_type
#> 1                                                            application/pdf
#> 2                                                                  image/png
#> 3                                                                 image/jpeg
#> 4                                                                 image/jpeg
#> 5                                                                  image/gif
#> 6                                                                 image/webp
#> 7                                                                 image/tiff
#> 8                                                                 image/tiff
#> 9                                                          application/dicom
#> 10   application/vnd.openxmlformats-officedocument.wordprocessingml.document
#> 11         application/vnd.openxmlformats-officedocument.spreadsheetml.sheet
#> 12 application/vnd.openxmlformats-officedocument.presentationml.presentation
#> 13                                   application/vnd.oasis.opendocument.text
#> 14                            application/vnd.oasis.opendocument.spreadsheet
#> 15                                                        application/msword
#> 16                                                  application/vnd.ms-excel
#> 17                                                                text/plain
#> 18                                                                  text/csv
#> 19                                            application/vnd.apache.parquet
```
