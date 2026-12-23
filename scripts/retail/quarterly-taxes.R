# Apply the taxability calendar and average monthly rates using sales weights.
library(data.table)

sales_data <- fread("Data/sales_monthly_2006-2016.csv", select = c(
  "store_code_uc", "product_module_code", "year", "month", "sales", "nweeks",
  "fips_state", "fips_county"
))
county_rates <- fread("rates/county_monthly_tax_rates.csv", select = c(
  "year", "month", "fips_state", "fips_county", "sales_tax", "state_tax"
))
calendar <- fread("rates/taxability.csv", select = c(
  "year", "month", "fips_state", "product_module_code", "taxability", "reduced_rate"
))
state_rates <- fread("policy/expanded_state_sales.csv")
state_rates[, year := as.numeric(sub(".*/", "", date))]
state_rates[, month := as.integer(sub("/.*", "", date))]
# The historical code assigned January to December in file order.
stopifnot(identical(state_rates$month, rep(1:12, nrow(state_rates) / 12)))
state_rates[, state_tax := sales_tax_rate / 100]
state_rates <- state_rates[, .(year, month, fips_state, state_tax)]

# For dates outside the ONESOURCE sample, hold the local component at the
# nearest endpoint and add the corresponding month's state rate.
counties <- unique(sales_data[, .(fips_state, fips_county)])
extend_rates <- function(endpoint, years) {
  local_rates <- merge(counties, endpoint, by = c("fips_state", "fips_county"))
  setnames(local_rates, "state_tax", "endpoint_state_tax")
  extended <- data.table()
  for (y in years) {
    for (m in 1:12) {
      local_rates[, year := y]
      local_rates[, month := m]
      extended <- rbind(extended, local_rates)
    }
  }
  extended <- merge(extended, state_rates, by = c("fips_state", "year", "month"))
  extended[, sales_tax := sales_tax - endpoint_state_tax + state_tax]
  extended[, .(year, month, fips_state, fips_county, sales_tax, state_tax)]
}
before <- extend_rates(county_rates[year == 2008 & month == 1], c(2006, 2007))
after <- extend_rates(county_rates[year == 2014 & month == 12], c(2015, 2016))
rates <- rbind(county_rates, before, after, fill = TRUE)
rates[, state_tax := NULL]

sales_data <- merge(sales_data, calendar, all.x = TRUE,
                    by = c("fips_state", "product_module_code", "year", "month"))
sales_data <- merge(sales_data, rates,
                    by = c("fips_state", "fips_county", "year", "month"))

# The reduced rate takes precedence when the calendar specifies one.
sales_data[, sales_tax := 1 + sales_tax]
sales_data[, reduced_rate := 1 + reduced_rate]
sales_data[, sales_tax := ifelse(taxability == 0, 1, sales_tax)]
sales_data[, sales_tax := ifelse(taxability == 2, NA, sales_tax)]
sales_data[, sales_tax := ifelse(!is.na(reduced_rate), reduced_rate, sales_tax)]

# The monthly file reports average weekly sales. Restore monthly totals.
sales_data[, sales := sales * nweeks]
sales_data[, quarter := ceiling(month / 3)]
quarterly <- sales_data[, .(
  sales_tax_wtd = weighted.mean(sales_tax, w = sales)
), by = .(store_code_uc, product_module_code, year, quarter)]
fwrite(quarterly, "Data/quarterly_tax_rates.csv")
