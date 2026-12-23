# Append the quarterly quantity indices before taking logarithms.
library(data.table)
source("code/math.R")
source("code/upc.R")

codes <- commandArgs(trailingOnly = TRUE)
quantities <- append_indices(codes, "Quantity_index", "quant_index")
quantities[, quant_index := archived_math(quant_index, "log")]
setnames(quantities, "quant_index", "ln_quantity3")
fwrite(quantities, "Data/Nielsen/Quarterly_quantity_quality_indices.csv")
