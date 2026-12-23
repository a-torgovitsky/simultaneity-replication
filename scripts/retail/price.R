# Construct quarterly price indices after removing UPC effects.
library(data.table)
source("code/math.R")
source("code/upc.R")
source("code/price-common.R")

for (code in commandArgs(trailingOnly = TRUE)) {
  build_prices(code)
}
