# Combine UPC means across blocks of weekly files.
library(data.table)
source("code/math.R")
source("code/upc.R")
source("code/price-common.R")

upc_means <- function(panel) {
  panel[, price := archived_math(sales / quantity, "log")]
  panel[, .(
    UPC_mean = weighted.mean(price, w = sales),
    sales = sum(sales)
  ), by = .(upc)]
}

# Fit each part using the pooled UPC means, retaining sales for the final
# weighted average across the two sets of years.
price_part <- function(panel) {
  residualize_prices(panel)
  effects <- panel[, .(
    UPC_net = weighted.mean(price - pindex, w = sales),
    sales = sum(sales)
  ), by = .(upc)]
  list(effects = effects, index = store_prices(panel))
}

build_split_prices <- function(code) {
  # Only one block of weekly records fits in memory at a time.
  panel <- read_price_years(code, 2006:2010)
  first <- upc_means(panel)
  rm(panel)
  panel <- read_price_years(code, 2011:2014)
  second <- upc_means(panel)
  pooled <- rbind(first, second)
  pooled <- pooled[, .(mean_price = weighted.mean(UPC_mean, w = sales)),
                   by = .(upc)]

  # Finish the later years before reloading the early years.
  panel <- merge(panel, pooled, by = "upc", all = FALSE)
  second <- price_part(panel)
  rm(panel)
  panel <- read_price_years(code, 2006:2010)
  panel <- merge(panel, pooled, by = "upc", all = FALSE)
  panel[, price := archived_math(sales / quantity, "log")]
  first <- price_part(panel)
  rm(panel)

  effects <- rbind(first$effects, second$effects)
  effects <- effects[, .(UPC_net = weighted.mean(UPC_net, w = sales)),
                     by = .(upc)]
  fwrite(effects, index_path(code, "UPC"))

  # Each part already contains one row per store and quarter. The two sets
  # of years are disjoint, so their rows can be appended in calendar order.
  index <- rbind(first$index, second$index)
  add_module(index, code)
  fwrite(index, index_path(code, "Index"))
}

for (code in commandArgs(trailingOnly = TRUE)) {
  build_split_prices(code)
}
