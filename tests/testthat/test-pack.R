make_app <- function() {
  d <- withr::local_tempdir(.local_envir = parent.frame())
  writeLines(c("library(shiny)", "library(bslib)", "x <- DT::datatable", "ui <- fluidPage()",
               "server <- function(input, output) {}", "shinyApp(ui, server)"), file.path(d, "app.R"))
  dir.create(file.path(d, "data")); writeLines("x", file.path(d, "data", "live.db"))
  dir.create(file.path(d, "config")); writeLines("k", file.path(d, "config", ".caims_secret"))
  writeLines("K=1", file.path(d, ".Renviron"))
  dir.create(file.path(d, "migrations")); writeLines("# m", file.path(d, "migrations", "0001_init.R"))
  dir.create(file.path(d, "tools")); writeLines("BrassDB::brass_job_worker(list())", file.path(d, "tools", "worker.R"))
  d
}

test_that("brass_pack writes a complete pack without data or secrets", {
  app <- make_app()
  out <- withr::local_tempdir()
  pack <- brass_pack(app, out, app = "demo", version = "1.0.0", processes = 3, max_connections = 60,
                     download = FALSE, worker = "tools/worker.R", extra_env = c(DEMO_MODE = "on"))
  expect_true(dir.exists(pack))
  files <- list.files(pack, recursive = TRUE, all.files = TRUE)
  # app copied without data or secrets
  expect_true("app/app.R" %in% files)
  expect_true("app/migrations/0001_init.R" %in% files)
  expect_false(any(grepl("live\\.db|caims_secret|\\.Renviron", files)))
  # every template rendered
  txt <- unlist(lapply(file.path(pack, files[!grepl("^app/", files)]), readLines, warn = FALSE))
  left <- regmatches(txt, gregexpr("\\{\\{[a-z_]+\\}\\}", txt))
  expect_length(unlist(left), 0)
  # packages found by scanning the app
  cran <- readLines(file.path(pack, "r-packages", "cran.txt"))
  expect_true(all(c("shiny", "bslib", "DT", "BrassDB") %in% cran) || all(c("shiny", "bslib", "DT") %in% cran))
  # three processes in compose, nginx and systemd
  compose <- readLines(file.path(pack, "docker", "compose.yaml"))
  expect_equal(sum(grepl("^  app[0-9]+:$", compose)), 3L)
  expect_true(any(grepl("^  worker:$", compose)))
  expect_true(any(grepl("max_connections=60", compose)))
  expect_true(any(grepl("DEMO_MODE: \"on\"", compose, fixed = TRUE)))
  ng <- readLines(file.path(pack, "systemd", "nginx.conf"))
  expect_equal(sum(grepl("server 127\\.0\\.0\\.1:383[89]|server 127\\.0\\.0\\.1:3840", ng)), 3L)
  expect_true(any(grepl("hash \\$brass_route consistent", ng)))
  expect_equal(sum(grepl("server app[0-9]:3838", readLines(file.path(pack, "docker", "nginx.conf")))), 3L)
  inst <- readLines(file.path(pack, "systemd", "install.sh"))
  expect_true(any(grepl("demo@3838.service demo@3839.service demo@3840.service", inst, fixed = TRUE)))
  expect_true(any(grepl("DEMO_MODE=on", inst, fixed = TRUE)))
  expect_true(file.exists(file.path(pack, "systemd", "worker.service")))
  meta <- read.dcf(file.path(pack, "pack.dcf"))
  expect_equal(meta[, "Processes"], c(Processes = "3"))
  expect_true(file.exists(file.path(pack, "PACK.md")))
  # Windows keeps no executable bit: PACK.md says to chmod the scripts on the server
  if (.Platform$OS.type != "windows") expect_true(file.access(file.path(pack, "docker", "install.sh"), 1) == 0)
  # the docker upgrade script keeps Docker's own template syntax
  expect_true(any(grepl("{{.State.Health.Status}}", readLines(file.path(pack, "docker", "upgrade.sh")), fixed = TRUE)))
})

test_that("brass_pack refuses bad names, missing apps and an existing pack", {
  app <- make_app()
  out <- withr::local_tempdir()
  expect_error(brass_pack(app, out, app = "Demo App", version = "1"), class = "brassdb_config")
  expect_error(brass_pack(app, out, app = "demo", version = "1 0"), class = "brassdb_config")
  expect_error(brass_pack(withr::local_tempdir(), out, app = "demo", version = "1", download = FALSE), class = "brassdb_config")
  expect_error(brass_pack(app, out, app = "demo", version = "1", download = FALSE, worker = "nope.R"), class = "brassdb_config")
  brass_pack(app, out, app = "demo", version = "1", download = FALSE)
  expect_error(brass_pack(app, out, app = "demo", version = "1", download = FALSE), class = "brassdb_config")
})

test_that("TLS settings reach the native nginx config", {
  app <- make_app()
  out <- withr::local_tempdir()
  pack <- brass_pack(app, out, app = "demo", version = "2", processes = 2, download = FALSE,
                     http_port = 443, tls_cert = "/etc/ssl/demo.crt", tls_key = "/etc/ssl/demo.key")
  ng <- readLines(file.path(pack, "systemd", "nginx.conf"))
  expect_true(any(grepl("listen 443 ssl;", ng, fixed = TRUE)))
  expect_true(any(grepl("ssl_certificate /etc/ssl/demo.crt;", ng, fixed = TRUE)))
  expect_false(file.exists(file.path(pack, "systemd", "worker.service")))
})

test_that("local tarballs are renamed to Package_Version in the pack", {
  app <- make_app()
  src <- withr::local_tempdir()
  dir.create(file.path(src, "mypkg"))
  writeLines(c("Package: mypkg", "Version: 1.2.3", "Title: x", "Imports: jsonlite"), file.path(src, "mypkg", "DESCRIPTION"))
  tb <- file.path(src, "weird-name.tar.gz")
  withr::with_dir(src, utils::tar(basename(tb), "mypkg", compression = "gzip"))
  out <- withr::local_tempdir()
  pack <- brass_pack(app, out, app = "demo", version = "3", download = FALSE, local_packages = tb)
  expect_true(file.exists(file.path(pack, "r-packages", "local", "mypkg_1.2.3.tar.gz")))
  expect_identical(readLines(file.path(pack, "r-packages", "local", "ORDER")), "mypkg_1.2.3.tar.gz")
  expect_identical(unname(tools::md5sum(file.path(pack, "r-packages", "local", "mypkg_1.2.3.tar.gz"))), unname(tools::md5sum(tb)))
  expect_true(any(grepl("--cran-only", readLines(file.path(pack, "docker", "Dockerfile")), fixed = TRUE)))
  expect_true(any(grepl("BRASSDB_ANALYTICS_DIR: /analytics", readLines(file.path(pack, "docker", "compose.yaml")), fixed = TRUE)))
  expect_true("jsonlite" %in% readLines(file.path(pack, "r-packages", "cran.txt")))
  expect_false("mypkg" %in% readLines(file.path(pack, "r-packages", "cran.txt")))
})

test_that("apps that use brass_analytics() get duckdb in their pack", {
  d <- withr::local_tempdir()
  writeLines(c("library(shiny)", "r <- brass_analytics('SELECT 1')"), file.path(d, "app.R"))
  expect_true("duckdb" %in% BrassDB:::pack_detect_packages(d))
  writeLines("library(shiny)", file.path(d, "app.R"))
  expect_false("duckdb" %in% BrassDB:::pack_detect_packages(d))
})

test_that("pack files have LF line endings on every platform", {
  app <- make_app()
  out <- withr::local_tempdir()
  pack <- brass_pack(app, out, app = "demo", version = "4", download = FALSE, worker = "tools/worker.R")
  files <- list.files(pack, recursive = TRUE, full.names = TRUE)
  files <- files[!grepl("/app/|\\.tar\\.gz$", files)]
  has_cr <- vapply(files, function(f) any(readBin(f, "raw", file.size(f)) == as.raw(13L)), logical(1))
  expect_identical(unname(files[has_cr]), character())
  expect_true(any(grepl("install\\.sh$", files)))
})

test_that("brass_pack works when the output path holds regular expression characters", {
  app <- make_app()
  out <- file.path(withr::local_tempdir(), "rel (1)+[x]")
  dir.create(out)
  pack <- brass_pack(app, out, app = "demo", version = "5", download = FALSE)
  expect_true(file.exists(file.path(pack, "PACK.md")))
  # the app's own files are copied as they are, never rendered as templates
  writeLines("x <- '{{app}}'", file.path(app, "keep.R"))
  pack2 <- brass_pack(app, out, app = "demo", version = "6", download = FALSE)
  expect_identical(readLines(file.path(pack2, "app", "keep.R")), "x <- '{{app}}'")
})
