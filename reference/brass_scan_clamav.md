# Scan uploads with ClamAV

Returns a `scan` function for
[`brass_document_policy()`](https://brassbe1982.github.io/BrassDB/reference/brass_document_policy.md)
that runs `clamdscan` (the ClamAV daemon, fast) or `clamscan` on each
upload. Exit status 0 is clean, 1 is a virus (the file is refused with
ClamAV's finding), anything else is an error and refuses the file as
well.

## Usage

``` r
brass_scan_clamav(command = "clamdscan", args = NULL)
```

## Arguments

- command:

  `"clamdscan"` (default; needs `clamav-daemon` running) or
  `"clamscan"`, or a full path.

- args:

  Extra arguments. `clamdscan` gets `--fdpass` so the daemon can read
  files it has no permission for.

## Value

A function `function(path, info)`.

## Examples

``` r
scan <- brass_scan_clamav()
is.function(scan)
#> [1] TRUE
# brass_document_policy(scan = scan) checks every stored document with ClamAV
```
