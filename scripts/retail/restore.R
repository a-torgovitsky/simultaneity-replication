# Use the project's renv to install the raw-data packages in WORK/library.
args <- commandArgs(trailingOnly = TRUE)
stopifnot(length(args) == 1L)
source("renv/activate.R")
lib <- args[1L]
dir.create(lib, recursive = TRUE, showWarnings = FALSE)
renv::restore(library = lib, lockfile = "scripts/retail/renv.lock", prompt = FALSE)
