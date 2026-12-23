# Combine quarterly store series and average quarters within each semester.
library(data.table)

read_quarters <- function(read_nonfood = readstata13::read.dta13) {
  # Match the chained indices, the UPC-adjusted price index and quarterly sales.
  keys <- c("store_code_uc", "product_module_code", "year", "quarter")
  food <- fread("Data/Nielsen/price_quantity_indices_food.csv")
  geography <- intersect(names(food), c("fips_state", "fips_county"))
  if (length(geography)) food[, (geography) := NULL]
  nonfood <- as.data.table(read_nonfood(
    "Data/Nielsen/Price_quantity_indices_nonfood.dta"
  ))
  panel <- rbind(food, nonfood)
  panel <- panel[year <= 2016]
  rm(food, nonfood)
  gc()

  prices <- fread("Data/Nielsen/Quarterly_old_pi.csv")
  panel <- merge(panel, prices, by = keys)
  rm(prices)

  sales_data <- fread("Data/sales_quarterly_2006-2016.csv")
  sales_data <- sales_data[year <= 2016, .(
    store_code_uc, product_module_code, fips_county, fips_state, quarter, year, sales
  )]
  panel <- merge(panel, sales_data,
                 by = c("store_code_uc", "quarter", "year", "product_module_code"))
  rm(sales_data)
  gc()

  taxes <- fread("Data/quarterly_tax_rates.csv")
  panel <- merge(panel, taxes, by = keys, all.x = TRUE)
  rm(taxes)
  panel[, ln_sales_tax := archived_math(sales_tax_wtd, "log")]
  panel[, ln_cpricei2 := ln_pricei2 + ln_sales_tax]
  panel[, cpricei := pricei * sales_tax_wtd]
  panel <- panel[year %in% 2006:2016 & !is.na(cpricei)]

  quantities <- fread("Data/Nielsen/Quarterly_quantity_quality_indices.csv")
  panel <- merge(panel, quantities, by = keys)
  rm(quantities)
  panel
}

semester_means <- function(panel) {
  # The additional price and quantity measures enter the sample restrictions,
  # even though the county panel uses only the UPC-adjusted measures.
  panel[, ln_cpricei := archived_math(cpricei, "log")]
  panel[, ln_pricei := archived_math(pricei, "log")]
  panel[, ln_quantity := archived_math(sales, "log") - ln_pricei]
  panel[, ln_quantity2 := archived_math(quantityi, "log")]
  panel[, base.sales := sales[year == 2008 & quarter == 1],
        by = .(store_code_uc, product_module_code)]

  panel <- panel[
    !is.na(base.sales) & !is.na(sales) & !is.na(ln_cpricei) &
      !is.na(ln_pricei) & !is.na(ln_sales_tax) & !is.na(ln_quantity) &
      !is.na(ln_quantity2) & !is.na(ln_cpricei2) & !is.na(ln_pricei2) &
      !is.na(ln_quantity3)
  ]

  # Retain complete store and module histories.
  pairs <- panel[, .(n = .N), by = .(store_code_uc, product_module_code)]
  pairs <- pairs[n == 44L]
  setkey(panel, store_code_uc, product_module_code)
  setkey(pairs, store_code_uc, product_module_code)
  panel <- panel[pairs]
  setkey(panel, store_code_uc, product_module_code, year, quarter)

  panel[, semester := 1 + (quarter >= 3 & quarter <= 4) * 1]
  panel <- panel[, .(
    ln_cpricei2 = mean(ln_cpricei2),
    ln_pricei2 = mean(ln_pricei2),
    ln_quantity3 = mean(ln_quantity3),
    ln_sales_tax = mean(ln_sales_tax),
    base.sales = mean(base.sales),
    sales = mean(sales)
  ), by = .(fips_state, fips_county, store_code_uc, product_module_code,
            year, semester)]
  panel
}

add_identifiers <- function(panel) {
  # Assign Census regions and divisions from state FIPS.
  geo_dt <- structure(list(
    fips_state = c(1L, 2L, 4L, 5L, 6L, 8L, 9L, 10L, 12L, 13L, 15L, 16L, 17L, 18L,
                   19L, 20L, 21L, 22L, 23L, 24L, 25L, 26L, 27L, 28L, 29L, 30L,
                   31L, 32L, 33L, 34L, 35L, 36L, 37L, 38L, 39L, 40L, 41L, 42L,
                   44L, 45L, 46L, 47L, 48L, 49L, 50L, 51L, 53L, 54L, 55L, 56L),
    region = c(3L, 4L, 4L, 3L, 4L, 4L, 1L, 3L, 3L, 3L, 4L, 4L, 2L, 2L, 2L, 2L, 3L,
               3L, 1L, 3L, 1L, 2L, 2L, 3L, 2L, 4L, 2L, 4L, 1L, 1L, 4L, 1L, 3L, 2L,
               2L, 3L, 4L, 1L, 1L, 3L, 2L, 3L, 3L, 4L, 1L, 3L, 4L, 3L, 2L, 4L),
    division = c(6L, 9L, 8L,  7L, 9L, 8L, 1L, 5L, 5L, 5L, 9L, 8L, 3L, 3L, 4L, 4L,
                 6L, 7L, 1L, 5L, 1L, 3L, 4L, 6L, 4L, 8L, 4L, 8L, 1L, 2L, 8L, 2L,
                 5L, 4L, 3L,  7L, 9L, 2L, 1L, 5L, 4L, 6L, 7L, 8L, 1L, 5L, 9L, 5L, 3L, 8L)),
    class = "data.frame", row.names = c(NA, -50L))
  setDT(geo_dt)

  panel <- merge(panel, geo_dt, by = "fips_state")

  # Assign identifiers before dropping the first semester, as in the paper.
  panel[, cal_time := 2 * year + semester]
  panel[, module_by_state := .GRP, by = .(product_module_code, fips_state)]
  panel[, region_by_module_by_time := .GRP,
        by = .(region, product_module_code, cal_time)]
  panel[, division_by_module_by_time := .GRP,
        by = .(division, product_module_code, cal_time)]

  panel <- panel[order(store_code_uc, product_module_code, cal_time)]
  panel <- panel[between(year, 2006, 2016)]
  panel <- panel[year >= 2007 | (year == 2006 & semester >= 2)]
  panel[, c("region", "division") := NULL]
  panel
}

if (sys.nframe() == 0L) {
  source("code/math.R")
  panel <- read_quarters()
  panel <- semester_means(panel)
  panel <- add_identifiers(panel)
  fwrite(panel, "Data/Nielsen/semester_nielsen_data.csv")
}
