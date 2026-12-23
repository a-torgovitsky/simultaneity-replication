normalize_l_col <- function(df) {
  if ("l" %in% names(df)) return(df)
  if ("k" %in% names(df)) {
    warning(
      "Column 'k' found instead of 'l' — looks like these results were produced with ",
      "an older version of the module. Rerun if possible.",
      call. = FALSE
    )
    return(dplyr::rename(df, l = k))
  }
  stop("Results CSV has neither an 'l' nor a 'k' column.")
}

pivot_longer_bounds <- function(df, val = "q") {
  df %>% pivot_longer(cols = c(lb, ub), names_to = "bound", values_to = val)
}

join_style_map <- function(df, sm) {
  df %>%
    left_join(sm, by = c("spec")) %>%
    mutate(
      spec = factor(spec, levels = sm$spec),
    )
}

make_outfn <- function(fn) {
  paste0(tools::file_path_sans_ext(fn), ".pdf")
}
