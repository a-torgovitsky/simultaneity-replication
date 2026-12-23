# Use the same log and exp routines as the original price and quantity series.
archived_binary <- Sys.getenv("RETAIL_MATH")
archived_math <- function(value, operation) {
  value <- as.double(value)
  if (!length(value)) return(value)
  input <- tempfile()
  output <- tempfile()
  on.exit(unlink(c(input, output)))
  writeBin(value, input, size = 8)
  status <- system2(archived_binary, c(operation, shQuote(input), shQuote(output)))
  stopifnot(status == 0L, file.size(output) == 8 * length(value))
  result <- readBin(output, what = double(), n = length(value), size = 8)
  stopifnot(length(result) == length(value))
  result
}
