# County aggregation from simrandcoef_regressions_sales_data.R, November 26, 2025.
library(data.table)

build_county_panel <- function(input, output) {
  input <- normalizePath(input, mustWork = TRUE)
  if (identical(input, normalizePath(output, mustWork = FALSE))) {
    stop("Choose different input and output files.")
  }

  keys <- c("fips_state", "fips_county", "product_module_code", "cal_time")
  identifiers <- c("year", "semester", "module_by_time", "module_by_state",
                   "region_by_module_by_time", "division_by_module_by_time")
  levels <- c("ln_pricei2", "ln_cpricei2", "ln_quantity3", "ln_sales_tax")
  measures <- c(levels, paste0("DL.", levels))
  columns <- c(keys, identifiers, measures, "base.sales", "sales",
               "store_code_uc", "non_imp_tax_strong")
  stores <- fread(file = input, select = columns)
  missing <- setdiff(columns, names(stores))
  if (length(missing)) stop("Missing input columns: ", paste(missing, collapse = ", "))
  stores <- stores[non_imp_tax_strong == 1]
  if (!nrow(stores)) stop("No rows satisfy non_imp_tax_strong == 1.")
  message("Retained ", nrow(stores), " store-module-period observations.")

  weighted_mean <- function(x, w) {
    ok <- !is.na(x) & !is.na(w)
    if (!any(ok)) return(NA_real_)
    sum(x[ok] * w[ok]) / sum(w[ok])
  }

  # by preserves the input's first-seen group order, including within-group order.
  counties <- stores[, .(
    year = year[1L],
    semester = semester[1L],
    module_by_time = module_by_time[1L],
    module_by_state = module_by_state[1L],
    region_by_module_by_time = region_by_module_by_time[1L],
    division_by_module_by_time = division_by_module_by_time[1L],
    ln_pricei2 = weighted_mean(ln_pricei2, sales),
    ln_cpricei2 = weighted_mean(ln_cpricei2, sales),
    ln_quantity3 = weighted_mean(ln_quantity3, sales),
    ln_sales_tax = weighted_mean(ln_sales_tax, sales),
    DL.ln_pricei2 = weighted_mean(DL.ln_pricei2, sales),
    DL.ln_cpricei2 = weighted_mean(DL.ln_cpricei2, sales),
    DL.ln_quantity3 = weighted_mean(DL.ln_quantity3, sales),
    DL.ln_sales_tax = weighted_mean(DL.ln_sales_tax, sales),
    base.sales = sum(base.sales, na.rm = TRUE),
    sales = sum(sales, na.rm = TRUE),
    N_store = uniqueN(store_code_uc)
  ), by = keys]

  temporary <- tempfile(".county-", tmpdir = dirname(output))
  on.exit(unlink(temporary), add = TRUE)
  fwrite(counties, file = temporary)
  if (!file.rename(temporary, output)) stop("Could not publish ", output)
  message("Wrote ", nrow(counties), " county-module-period observations across ",
          uniqueN(counties$product_module_code), " modules, ",
          uniqueN(counties, by = c("fips_state", "fips_county")), " counties and ",
          uniqueN(counties$cal_time), " periods.")
}

args <- commandArgs(trailingOnly = TRUE)
if (length(args) != 2L) stop("Usage: Rscript R/retail-data.R INPUT.csv OUTPUT.csv")
build_county_panel(args[1L], args[2L])
