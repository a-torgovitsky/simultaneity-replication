# Reproduce the separate store-quarter calculation for module 2510M3603.
library(data.table)
source("code/math.R")
source("code/upc.R")
source("code/price-common.R")

for (code in commandArgs(trailingOnly = TRUE)) {
  build_prices(code, use_unique = TRUE)
}
