# Construct two-year changes and select the store observations used by the paper.
library(data.table)

# Select only the fields that enter the sample and county calculation, even
# when starting from the wider archived semester file.
panel <- fread("Data/Nielsen/semester_nielsen_data.csv", select = c(
  "fips_state", "fips_county", "store_code_uc", "product_module_code",
  "year", "semester", "ln_cpricei2", "ln_pricei2", "ln_quantity3",
  "ln_sales_tax", "base.sales", "sales", "cal_time", "module_by_state",
  "region_by_module_by_time", "division_by_module_by_time"
))
panel <- panel[order(store_code_uc, product_module_code, year, semester)]

# The balanced panel has two observations per year. Form differences before
# restricting the sample to years for which both endpoints have observed taxes.
panel[, DL.ln_cpricei2 := ln_cpricei2 - shift(ln_cpricei2, 4L),
      by = .(store_code_uc, product_module_code)]
panel[, DL.ln_pricei2 := ln_pricei2 - shift(ln_pricei2, 4L),
      by = .(store_code_uc, product_module_code)]
panel[, DL.ln_quantity3 := ln_quantity3 - shift(ln_quantity3, 4L),
      by = .(store_code_uc, product_module_code)]
panel[, DL.ln_sales_tax := ln_sales_tax - shift(ln_sales_tax, 4L),
      by = .(store_code_uc, product_module_code)]

# Recover the lagged price from the change, preserving the original rounding.
panel[, module_by_time := .GRP, by = .(product_module_code, semester, year)]
panel[, L.ln_cpricei2 := ln_cpricei2 - DL.ln_cpricei2]
panel[, dm.L.ln_cpricei2 := L.ln_cpricei2 - mean(L.ln_cpricei2, na.rm = TRUE),
      by = module_by_time]
panel[, dm.ln_cpricei2 := ln_cpricei2 - mean(ln_cpricei2, na.rm = TRUE),
      by = module_by_time]

# The lagged price must lie within both groups' ranges.
price_range <- function(x) {
  stats::quantile(x, probs = c(0.01, 0.99), na.rm = TRUE)
}
control <- price_range(panel[DL.ln_sales_tax == 0, dm.L.ln_cpricei2])
treated <- price_range(panel[DL.ln_sales_tax != 0, dm.L.ln_cpricei2])
current <- price_range(panel$dm.ln_cpricei2)

keys <- c("year", "semester", "fips_state", "fips_county",
          "product_module_code", "store_code_uc")
sample_keys <- panel[
  dm.L.ln_cpricei2 > max(treated[1L], control[1L]) &
    dm.L.ln_cpricei2 < min(treated[2L], control[2L]) &
    dm.ln_cpricei2 > current[1L] & dm.ln_cpricei2 < current[2L] &
    year > 2009 & year < 2015,
  ..keys
]
sample_keys[, non_imp_tax_strong := 1]

# This join also sets the order of stores in the county aggregation.
panel <- merge(panel, sample_keys, by = keys)
panel[, c("L.ln_cpricei2", "dm.L.ln_cpricei2", "dm.ln_cpricei2") := NULL]
fwrite(panel, "all_pi.csv")
