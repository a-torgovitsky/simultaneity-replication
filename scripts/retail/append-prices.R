# Append quarterly price indices in the module order used in the paper.
library(data.table)
source("code/upc.R")

codes <- commandArgs(trailingOnly = TRUE)
prices <- append_indices(codes, "Index", "pindex")
setnames(prices, "pindex", "ln_pricei2")
fwrite(prices, "Data/Nielsen/Quarterly_old_pi.csv")
