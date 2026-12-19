# Build the install pack of {{title}} for a server: Rscript deploy/pack.R <version>
# Writes ../{{name}}-<version>/ with Docker Compose and systemd targets.
library(BrassDB)
args <- commandArgs(trailingOnly = TRUE)
version <- if (length(args)) args[1] else readLines("VERSION")[1]
pack <- brass_pack(".", app = "{{name}}", version = version, out_dir = "..",
                   processes = {{processes}}, worker = "worker.R",
                   packages = c("shiny", "bslib", "BrassDB", "duckdb", "writexl"))
message("Pack ready: ", pack)
