# Paths use the original four-digit group and module codes, including zeros.
module_name <- function(code) {
  paste0("group_", substr(code, 1, 4), "_module_", substr(code, 6, 9))
}

index_path <- function(code, kind) {
  file.path("quarterly", paste0(kind, "_", module_name(code), ".csv"))
}

add_module <- function(x, code) {
  x[, product_module_code := substr(code, 6, 9)]
  invisible(x)
}

# Stata stores the UPC as a double. Reject a lossy conversion before merging.
checked_upc <- function(x) {
  value <- x[["upc"]]
  if (inherits(value, "integer64")) {
    numeric_value <- as.double(value)
    stopifnot(identical(bit64::as.integer64(numeric_value), value))
    set(x, j = "upc", value = numeric_value)
  } else if (is.integer(value)) {
    set(x, j = "upc", value = as.double(value))
  }
  x
}

read_map <- function(path) readstata13::read.dta13(path)

read_weekly <- function(code, y, with_sales = TRUE) {
  path <- file.path(
    "inputs/nielsen", y, "Movement_Files",
    paste0(substr(code, 1, 4), "_", y),
    paste0(substr(code, 6, 9), "_", y, ".tsv")
  )
  if (!file.exists(path)) return(NULL)

  # Compute weekly means by store and UPC. Only the price calculation uses sales.
  fields <- c("store_code_uc", "upc", "week_end", "units")
  if (with_sales) fields <- c(fields, "prmult", "price")
  weekly <- checked_upc(fread(path, select = fields))
  if (with_sales) {
    weekly[, sales := (price / prmult) * units]
    weekly <- weekly[, .(sales = mean(sales), units = mean(units)),
                     by = .(store_code_uc, upc, week_end)]
  } else {
    weekly <- weekly[, .(units = mean(units)),
                     by = .(store_code_uc, upc, week_end)]
  }
  weekly[, week_end := floor((week_end - y * 10000) / 100)]
  weekly[, quarter := ceiling((week_end / 12) * 4)]

  # Match the annual UPC version before converting units to physical quantity.
  versions <- as.data.table(read_map(paste0("maps/upc_version_", y, ".dta")))
  versions <- versions[, .(upc, upc_ver_uc)]
  weekly <- merge(weekly, versions, by = "upc", all = FALSE)
  rm(versions)
  products <- read_map(file.path(
    "maps/module_brand_by_module", paste0("module_brand_", module_name(code),
                                         ".dta")
  ))
  products <- products[, c("upc", "upc_ver_uc", "size1_amount", "multi")]
  weekly <- merge(weekly, products, by = c("upc", "upc_ver_uc"), all = FALSE)
  weekly[, quantity := units * size1_amount * multi]
  weekly[, c("units", "week_end", "upc_ver_uc", "size1_amount", "multi") := NULL]
  weekly
}

# Preserve the module order passed by prepare.py and each file's row order.
append_indices <- function(codes, kind, measure) {
  stopifnot(length(codes) > 0L)
  fields <- c("store_code_uc", "product_module_code", "year", "quarter",
              measure)
  panel <- data.table(NULL)
  for (code in codes) {
    index <- fread(index_path(code, kind))
    index <- index[, ..fields]
    panel <- rbind(panel, index)
  }
  panel
}
