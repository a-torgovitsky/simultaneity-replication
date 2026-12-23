#!/usr/bin/env Rscript

source(here::here("R", "setup.R"))

args <- commandArgs(trailingOnly = TRUE)
stopifnot(length(args) == 1)
fn <- args[1]

title_map <- c(
  "all" = "All Slopes",
  "B1d" = "Only expand demand slope",
  "B1s" = "Only expand supply slope",
  "Z1" = "Only expand instrument slope"
)
each_panels <- title_map[names(title_map) != "all"]

# Read fishsmooth.csv
csv_path <- file.path(fn, "fishsmooth.csv")
if (!file.exists(csv_path)) {
  stop("Expected file not found: ", csv_path)
}
df <- read_csv(csv_path, show_col_types = FALSE) %>% normalize_l_col()

# Panel titles; the exp == "common" rows (WALD, TRUE) apply to every panel
df <- df %>%
  mutate(panel = title_map[as.character(exp)])
df_common <- df %>% filter(exp == "common")
df <- df %>% filter(exp != "common")

# fishsmooth.csv reports E[B^d_p] >= 0 and the Wald estimand as a slope (< 0);
# plot slopes, -E[B^d_p]
df_common <- df_common %>%
  mutate(across(c(lb, ub), ~ if_else(source == "WALD", .x, -.x)))
df <- df %>%
  mutate(lb = -lb, ub = -ub)

# Each series has its own marker shape and "Full (Grid)" is dashed, so that
# the series can be told apart without colour
style_map <- tribble(
  ~spec         , ~color           , ~shape , ~linetype ,
  "Full"        , palette["peach"] ,     17 , "solid"   ,
  "Full (Grid)" , palette["sky"]   ,      2 , "42"      ,
  "Lim (ℓ = 1)" , palette["red"]   ,     16 , "solid"   ,
  "Lim (ℓ = 2)" , palette["green"] ,     15 , "solid"   ,
  "Lim (ℓ = 3)" , palette["blue"]  ,     18 , "solid"   ,
  "Lim (ℓ = 4)" , palette["black"] ,      1 , "solid"   ,
  "Lim (ℓ = 5)" , palette["pink"]  ,      0 , "solid"
)

smoothlabs <- labs(
  x = "Basis Dimension",
  y = "Bounds",
  color = "Specification",
  shape = "Specification",
  linetype = "Specification"
)

prepare_plot_data <- function(df, style_map) {
  df %>%
    filter(source %in% c("FULL", "FULL_GRID", "LIM")) %>%
    pivot_longer_bounds(val = "value") %>%
    mutate(
      spec = case_when(
        source == "FULL" ~ "Full",
        source == "FULL_GRID" ~ "Full (Grid)",
        source == "LIM" ~ paste0("Lim (ℓ = ", l, ")"),
        TRUE ~ NA_character_
      ),
      # use the dimension actually used for each method
      basisdim = if_else(source == "LIM", basisdim_lim, basisdim_full)
    ) %>%
    join_style_map(style_map) %>%
    # draw the full-information bounds last
    mutate(draw_last = as.integer(source == "FULL")) %>%
    arrange(draw_last, spec, bound, basisdim) %>%
    select(-draw_last)
}

reference_hlines <- function(wald_value, true_value) {
  list(
    geom_hline(
      yintercept = wald_value,
      linetype = "dotted",
      linewidth = 0.3
    ),
    annotate(
      "label",
      x = Inf,
      y = wald_value,
      label = paste0("Wald = ", sprintf("%.2f", wald_value)),
      hjust = 1.05,
      vjust = -0.3,
      size = 2.2,
      label.size = 0.2,
      family = "Times"
    ),
    geom_hline(
      yintercept = true_value,
      linetype = "dashed",
      linewidth = 0.3
    ),
    annotate(
      "label",
      x = Inf,
      y = true_value,
      label = paste0("Truth = ", sprintf("%.2f", true_value)),
      hjust = 1.05,
      vjust = 1.3,
      size = 2.2,
      label.size = 0.2,
      family = "Times"
    )
  )
}

base_smooth_plot <- function(df_plot, style_map, custom_ticks = TRUE) {
  p <- ggplot(df_plot) +
    bounds_lines(linewidth = 0.4, xvar = basisdim, yvar = value) +
    bounds_points(size = 1.5, xvar = basisdim, yvar = value) +
    smoothlabs

  if (custom_ticks) {
    # Build custom breaks and labels
    # FULL positions: show basisdim_full with basisdim_lim underneath in parens
    full_ticks <- df_plot %>%
      filter(source %in% c("FULL", "FULL_GRID")) %>%
      distinct(basisdim, basisdim_lim) %>%
      mutate(
        label = paste0(
          scales::comma(basisdim),
          "\n(",
          scales::comma(basisdim_lim),
          ")"
        )
      )

    min_full <- min(full_ticks$basisdim)

    # LIM positions: only show ticks below the smallest FULL tick
    lim_ticks <- df_plot %>%
      filter(source == "LIM", basisdim < min_full) %>%
      distinct(basisdim) %>%
      mutate(label = scales::comma(basisdim))

    all_ticks <- bind_rows(lim_ticks, full_ticks) %>%
      distinct(basisdim, .keep_all = TRUE) %>%
      arrange(basisdim)

    p <- p +
      scale_x_log10(
        breaks = all_ticks$basisdim,
        labels = all_ticks$label,
        expand = expansion(mult = c(0.1, 0.25))
      )
  } else {
    p <- p +
      scale_x_log10(
        labels = scales::comma,
        expand = expansion(mult = c(0.1, 0.25))
      )
  }

  y_min <- min(df_plot$value, na.rm = TRUE)

  p +
    scale_y_continuous(
      limits = c(y_min, 0),
      expand = expansion(mult = c(0.05, 0.05))
    ) +
    scale_color_manual(values = setNames(style_map$color, style_map$spec)) +
    scale_shape_manual(values = setNames(style_map$shape, style_map$spec)) +
    scale_linetype_manual(
      values = setNames(style_map$linetype, style_map$spec)
    ) +
    guides(
      color = guide_legend(nrow = nrow(style_map)),
      shape = guide_legend(nrow = nrow(style_map)),
      linetype = guide_legend(nrow = nrow(style_map))
    )
}

apply_smooth_theme <- function(p, ...) {
  applytheme(p, color = FALSE) +
    theme(
      axis.title.x = element_text(margin = margin(t = 10)),
      ...
    ) +
    legend_right
}

generate_plots <- function(df, df_common, style_map, fn) {
  # Get common reference values
  wald_value <- df_common %>%
    filter(source == "WALD") %>%
    pull(lb) %>%
    first()
  true_value <- df_common %>%
    filter(source == "TRUE") %>%
    pull(lb) %>%
    first()

  # All plot: "All Slopes" only
  df_all <- df %>% filter(panel == "All Slopes")
  df_plot_all <- prepare_plot_data(df_all, style_map)

  # Each plot: other three slope types, each as a full row (LIM only)
  df_each <- df %>%
    filter(panel != "All Slopes") %>%
    mutate(panel = factor(panel, levels = each_panels))
  df_plot_each <- prepare_plot_data(df_each, style_map) %>%
    filter(source == "LIM")

  p_all <- base_smooth_plot(df_plot_all, style_map) +
    reference_hlines(wald_value, true_value)
  p_all <- apply_smooth_theme(p_all)

  outfn_all <- file.path(fn, "fishsmooth.pdf")
  ggsave_custom(outfn_all, p_all, width = 7.5, height = 3)

  p_each <- base_smooth_plot(df_plot_each, style_map, custom_ticks = FALSE) +
    reference_hlines(wald_value, true_value) +
    facet_wrap(~panel, ncol = 1, scales = "free_y")
  p_each <- apply_smooth_theme(p_each, strip.text = element_text(size = 10))

  outfn_each <- file.path(fn, "fishsmooth-each.pdf")
  ggsave_custom(outfn_each, p_each, width = 7.5, height = 9)

  invisible(list(all = p_all, each = p_each))
}

generate_plots(df, df_common, style_map, fn)
