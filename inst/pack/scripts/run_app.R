# One app process of a BrassDB pack. Started N times, each on its own port,
# by systemd ({{app}}@<port>.service) or Docker Compose (service app<N>).
# The app opens its own BrassDB pools; BRASSDB_POOL_MAX (set by the pack from
# brass_pool_budget()) bounds each one, so N processes fit max_connections.
port <- as.integer(Sys.getenv("PORT", "3838"))
host <- Sys.getenv("HOST", "127.0.0.1")
app_dir <- Sys.getenv("BRASS_APP_DIR", "app")
suppressPackageStartupMessages(library(BrassDB))
options(shiny.port = port, shiny.host = host)
# Heartbeat through a one-connection pool of its own, so brass_runtime_status()
# and brass_doctor() see every process and the metrics of all its pools.
if (nzchar(Sys.getenv("BRASSDB_ENGINE"))) {
  hb <- tryCatch({
    cfg <- brass_config(pool_min = 0, pool_max = 1, application_name = "{{app}}/heartbeat")
    brass_pool(cfg, name = "brass_runtime")
    brass_runtime_start("{{app}}", role = "app", port = port, every = 30, pool = "brass_runtime")
  }, error = function(e) { message("BrassDB heartbeat off: ", conditionMessage(e)); NULL })
}
shiny::runApp(app_dir, port = port, host = host, launch.browser = FALSE)
