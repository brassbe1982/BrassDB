# Install the pack's R packages from its own source repository, offline.
# Usage: Rscript install.R <r-packages folder> [library]
args <- commandArgs(trailingOnly = TRUE)
dir <- normalizePath(args[1])
lib <- if (length(args) >= 2) args[2] else .libPaths()[1]
dir.create(lib, recursive = TRUE, showWarnings = FALSE)
.libPaths(c(lib, .libPaths()))
contrib <- file.path(dir, "src", "contrib")
# Compile C/C++ sources (duckdb, RPostgres) on every core.
if (!nzchar(Sys.getenv("MAKEFLAGS"))) Sys.setenv(MAKEFLAGS = paste0("-j", max(1L, parallel::detectCores())))
tools::write_PACKAGES(contrib, type = "source")
avail <- utils::available.packages(repos = paste0("file://", dir), type = "source")
inst <- utils::installed.packages(lib.loc = lib)
have <- inst[, "Version"][rownames(avail)]
need <- rownames(avail)[is.na(have) | have != avail[, "Version"]]
if (length(need)) {
  message("Installing ", length(need), " R packages into ", lib)
  utils::install.packages(need, lib = lib, repos = paste0("file://", dir), type = "source",
                          Ncpus = max(1L, parallel::detectCores() - 1L), quiet = TRUE)
}
missing <- setdiff(rownames(avail), rownames(utils::installed.packages(lib.loc = lib)))
if (length(missing)) stop("These packages did not install: ", paste(missing, collapse = ", "))
message("R packages ready: ", nrow(avail))
