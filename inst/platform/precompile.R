# Compile the theme's stylesheet once, at build time:
#   Rscript precompile.R
# Run it after every change to _brand.yml or R/theme.R, and commit
# bslib-precompiled/. Without it each R process compiles the stylesheet when
# its first visitor arrives, which takes several seconds.
library(bslib)
source("R/theme.R")
if (!platform_frontier) stop("precompile.R needs BRASS's bslib frontier build.")
unlink("bslib-precompiled", recursive = TRUE)
message("Stylesheet written: ", bs_theme_precompile(app_theme, "bslib-precompiled"))
