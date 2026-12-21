# Source tarballs a build machine always ships in its packs

The packages that are not on CRAN (BrassDB, BRASS's bslib frontier
build, BrassDB.enterprise) travel in a pack as source tarballs. Name
them once per machine instead of in every call: set the option
`brassdb.local_packages`, or the environment variable
`BRASSDB_LOCAL_PACKAGES`, to tarball files or folders holding them,
separated by `;`. When a folder (or the list) holds several versions of
one package, the highest version is used.

## Usage

``` r
brass_pack_local_packages(
  paths = getOption("brassdb.local_packages", Sys.getenv("BRASSDB_LOCAL_PACKAGES"))
)
```

## Arguments

- paths:

  Tarball files or folders. The default reads the option, then the
  environment variable.

## Value

The tarball paths, one per package, in a safe install order (BrassDB
before BrassDB.enterprise).

## Examples

``` r
brass_pack_local_packages(character())
#> character(0)
```
