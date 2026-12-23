# Monthly and quarterly store sales. Adapted from John Bonney's programs.
library(data.table)

modules <- scan("code/sample-modules.txt", what = integer(), quiet = TRUE)

read_sales_file <- function(path) as.data.table(readstata13::read.dta13(path))

read_stores <- function(y) {
  stores <- read_sales_file(sprintf("maps/stores_%d.dta", y))
  codes <- c("fips_state_code", "fips_county_code")
  stopifnot(!anyDuplicated(names(stores)), all(codes %in% names(stores)))
  fields <- c("fips_state", "fips_county")
  aliases <- intersect(fields, names(stores))
  if (length(aliases)) stores[, (aliases) := NULL]
  setnames(stores, codes, fields)
  stores
}

monthly_sales <- function(y) {
  stores <- read_stores(y)
  monthly <- data.table()
  for (part in c("I", "II", "III", "IV", "V", "VI")) {
    path <- sprintf("monthly/%d_monthly_master_file_part%s.dta", y, part)
    message("Reading ", path)
    block <- read_sales_file(path)
    block <- block[product_module_code %in% modules]
    block <- merge(block, stores, by = "store_code_uc", all.x = TRUE)
    # Grocery, drug and mass merchandise stores, in the original part order.
    block <- block[channel_code %in% c("M", "F", "D"), .(
      store_code_uc, month, year, product_group_code, product_module_code,
      sales, nweeks, fips_state, fips_county
    )]
    monthly <- rbind(monthly, block)
  }
  monthly
}

quarterly_sales <- function(monthly) {
  # The calendar join puts observations in month order before summing.
  calendar <- data.table(month = 1:12, quarter = rep(1:4, each = 3))
  ordered <- merge(monthly, calendar, by = "month")
  # Use the original grouped R sum to preserve floating-point rounding.
  totals <- ordered[, .(sales = sum(get("sales"))),
                    by = .(quarter, year, fips_state, fips_county,
                           product_group_code, store_code_uc, product_module_code)]
  totals[, product_group_code := NULL]
  totals
}

write_year <- function(y) {
  monthly <- monthly_sales(y)
  # Product group enters the quarterly sum. The tax weights need only the
  # store, module, month, geography, weekly sales and number of weeks.
  quarterly <- quarterly_sales(monthly)
  monthly[, product_group_code := NULL]
  fwrite(monthly, sprintf("Data/sales_monthly_%d.csv", y))
  fwrite(quarterly, sprintf("Data/sales_quarterly_%d.csv", y))
}

combine_years <- function(frequency) {
  # Reading the annual CSVs back preserves the precision of the original files.
  combined <- data.table()
  for (y in 2006:2016) {
    annual <- fread(sprintf("Data/sales_%s_%d.csv", frequency, y))
    combined <- rbind(combined, annual)
  }
  fwrite(combined, sprintf("Data/sales_%s_2006-2016.csv", frequency))
}

if (sys.nframe() == 0L) {
  for (y in 2006:2016) write_year(y)
  combine_years("monthly")
  combine_years("quarterly")
}
