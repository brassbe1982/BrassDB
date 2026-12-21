# Install the pack's R packages from its own source repository, offline.
# Usage: Rscript install.R <r-packages folder> [library] [--cran-only]
args <- commandArgs(trailingOnly = TRUE)
dir <- normalizePath(args[!startsWith(args, "--")][1])
pos <- args[!startsWith(args, "--")]
lib <- if (length(pos) >= 2) pos[2] else .libPaths()[1]
dir.create(lib, recursive = TRUE, showWarnings = FALSE)
.libPaths(c(lib, .libPaths()))
contrib <- file.path(dir, "src", "contrib")
# file:///C:/... on Windows, file:///srv/... on Linux (file:// + "C:\\..." would be a network path)
repo <- paste0("file:///", sub("^/+", "", normalizePath(dir, winslash = "/")))
# Compile C/C++ sources (duckdb, RPostgres) on every core.
if (!nzchar(Sys.getenv("MAKEFLAGS"))) Sys.setenv(MAKEFLAGS = paste0("-j", max(1L, parallel::detectCores())))
tools::write_PACKAGES(contrib, type = "source")
avail <- utils::available.packages(repos = repo, type = "source")
inst <- utils::installed.packages(lib.loc = lib)
have <- inst[, "Version"][rownames(avail)]
need <- rownames(avail)[is.na(have) | have != avail[, "Version"]]
if (length(need)) {
  # Large C++ packages first, one at a time, each compiling on every core
  # (a parallel install.packages() runs each package's make with one job).
  big <- intersect(c("duckdb", "arrow"), need)
  for (p in big) {
    message("Compiling ", p, " on ", Sys.getenv("MAKEFLAGS"), " (the slow step)")
    utils::install.packages(p, lib = lib, repos = repo, type = "source", Ncpus = 1L, quiet = TRUE)
  }
  rest <- setdiff(need, rownames(utils::installed.packages(lib.loc = lib)))
  message("Installing ", length(rest), " R packages into ", lib)
  # A CRAN package that needs one of your own packages (shiny needs bslib, and
  # the pack may carry a fork of bslib) cannot install yet: it is tried again
  # after the local packages, below.
  if (length(rest)) suppressWarnings(utils::install.packages(rest, lib = lib, repos = repo, type = "source",
                                                             Ncpus = max(1L, parallel::detectCores() - 1L), quiet = TRUE))
}
# Your own packages, from r-packages/local, in the order the pack lists them.
# `--cran-only` skips them (the Docker image installs them in a later layer).
local_dir <- file.path(dir, "local")
order <- file.path(local_dir, "ORDER")
# CRAN packages still missing whose own dependencies are all installed now
# (shiny once the bslib fork is in): a later local package may need them.
ready_cran <- function() {
  have <- rownames(utils::installed.packages(lib.loc = .libPaths()))
  missing <- setdiff(rownames(avail), have)
  deps <- tools::package_dependencies(missing, db = avail, which = c("Depends", "Imports", "LinkingTo"))
  missing[vapply(deps, function(d) all(d %in% c(have, rownames(utils::installed.packages(priority = "base")))), logical(1))]
}
if (!"--cran-only" %in% args && file.exists(order)) for (f in readLines(order)) {
  pkg <- sub("_.*$", "", f); ver <- sub("^[^_]+_(.*)\\.tar\\.gz$", "\\1", f)
  now <- utils::installed.packages(lib.loc = lib)[, "Version"][pkg]
  if (is.na(now) || now != ver) {
    for (round in 1:3) {
      wait <- ready_cran()
      if (!length(wait)) break
      message("Installing ", length(wait), " R packages that needed a local package: ", paste(wait, collapse = ", "))
      utils::install.packages(wait, lib = lib, repos = repo, type = "source",
                              Ncpus = max(1L, parallel::detectCores() - 1L), quiet = TRUE)
    }
    message("Installing ", pkg, " ", ver)
    utils::install.packages(file.path(local_dir, f), lib = lib, repos = NULL, type = "source", quiet = TRUE)
  }
  if (!pkg %in% rownames(utils::installed.packages(lib.loc = lib))) stop(pkg, " did not install")
}
# CRAN packages that waited for a local package, then anything that depends on them
cran_only <- "--cran-only" %in% args
for (round in 1:3) {
  missing <- setdiff(rownames(avail), rownames(utils::installed.packages(lib.loc = lib)))
  if (!length(missing) || cran_only) break
  message("Installing ", length(missing), " R packages that needed a local package: ", paste(missing, collapse = ", "))
  utils::install.packages(missing, lib = lib, repos = repo, type = "source",
                          Ncpus = max(1L, parallel::detectCores() - 1L), quiet = TRUE)
}
missing <- setdiff(rownames(avail), rownames(utils::installed.packages(lib.loc = lib)))
if (length(missing) && cran_only) message("Waiting for the local packages: ", paste(missing, collapse = ", "))
if (length(missing) && !cran_only) stop("These packages did not install: ", paste(missing, collapse = ", "))
message("R packages ready: ", nrow(avail))
