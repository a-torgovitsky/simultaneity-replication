# Store price indices and the UPC effects used in the quantity index.
read_price_years <- function(code, years) {
  panel <- data.table(NULL)
  for (y in years) {
    weekly <- read_weekly(code, y)
    if (is.null(weekly)) next
    weekly[, year := y]
    panel <- rbind(panel, weekly)
    rm(weekly)
  }
  if (!nrow(panel)) stop("No weekly observations for ", code)
  panel
}

# Average the residual log price within each store and quarter using sales.
residualize_prices <- function(panel) {
  panel[, cal_time := 4 * year + quarter]
  panel[, price_res := price - mean_price]
  panel[, pindex := weighted.mean(price_res, w = sales),
        by = .(store_code_uc, cal_time)]
  invisible(panel)
}

store_prices <- function(panel) {
  panel[, .(pindex = mean(pindex)), by = .(store_code_uc, year, quarter)]
}

build_prices <- function(code, use_unique = FALSE) {
  panel <- read_price_years(code, 2006:2016)
  panel[, price := archived_math(sales / quantity, "log")]
  panel[, mean_price := weighted.mean(price, w = sales), by = .(upc)]
  residualize_prices(panel)

  effects <- panel[, .(UPC_net = weighted.mean(price - pindex, w = sales)),
                   by = .(upc)]
  fwrite(effects, index_path(code, "UPC"))
  rm(effects)

  # Construct one price for each store and quarter.
  if (use_unique) {
    index <- unique(panel[, .(store_code_uc, year, quarter, pindex)])
  } else {
    index <- store_prices(panel)
  }
  add_module(index, code)
  fwrite(index, index_path(code, "Index"))
}
