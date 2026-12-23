# Construct quarterly quantities from the fitted UPC effects.
library(data.table)
source("code/math.R")
source("code/upc.R")

build_quantities <- function(code) {
  effects <- checked_upc(fread(index_path(code, "UPC")))
  effects <- effects[, .(upc, upc_factor = archived_math(UPC_net, "exp"))]

  panel <- data.table(NULL)
  for (y in 2006:2016) {
    weekly <- read_weekly(code, y, with_sales = FALSE)
    if (is.null(weekly)) next
    weekly <- merge(weekly, effects, by = "upc")
    weekly[, quant_index := upc_factor * quantity]
    weekly[, year := y]
    weekly <- weekly[, .(store_code_uc, year, quarter, quant_index)]
    # Use base R's sum in each group, bypassing data.table's optimized sum.
    quarterly <- weekly[, .(quant_index = sum(get("quant_index"))),
                        by = .(store_code_uc, year, quarter)]
    rm(weekly)
    panel <- rbind(panel, quarterly)
  }
  add_module(panel, code)
  fwrite(panel, index_path(code, "Quantity_index"))
}

for (code in commandArgs(trailingOnly = TRUE)) {
  build_quantities(code)
}
