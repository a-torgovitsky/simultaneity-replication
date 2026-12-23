#!/usr/bin/env Rscript

# Retail discrete welfare figure (paper Figure 14, with l = 2): incidence and
# change in deadweight loss per dollar of revenue change, against the tax rate,
# for one l with the Ramsey exclusion restriction. Bounds are green below the
# baseline tax rate and red above; the marginal estimate sits at the baseline.
#
# Usage: Rscript R/retail-discrete-welfare-plot.R <retail_res_csv> --l <l>
# The PDF is written next to the CSV.

source(here::here("R", "setup.R"))

BASELINE_TAX <- 0.072
TAX_RATES <- seq(0, 0.2, by = 0.02) # r1 values plotted
# Discrete target -> its marginal counterpart (plotted at the baseline)
MARGINAL_TARGET_MAP <- c(dicd = "micd", ddwl = "mdwl")

target_labels <- c(
  "dicd" = "Incidence",
  "ddwl" = "Change in DWL per dollar of revenue change"
)

add_target_label <- function(d) {
  d %>%
    mutate(target_label = factor(target_labels[target], levels = target_labels))
}

add_segment <- function(d) {
  d %>%
    mutate(
      segment = case_when(
        is.na(r1) ~ "marginal",
        r1 < BASELINE_TAX ~ "below",
        TRUE ~ "above"
      )
    )
}

# ── Data ──────────────────────────────────────────────────────────────────

read_welfare_data <- function(fn, ell) {
  df <- readr::read_csv(fn, show_col_types = FALSE) %>%
    normalize_l_col() %>%
    filter(l == ell, zoutman, drop == "onlyq")

  df_disc <- df %>%
    filter(
      target %in% names(MARGINAL_TARGET_MAP),
      round(r1, 4) %in% round(TAX_RATES, 4)
    ) %>%
    add_target_label() %>%
    mutate(x_pp = r1 * 100) %>%
    add_segment()

  # Each discrete target needs each tax rate exactly once, for both sources
  counts <- df_disc %>%
    filter(source %in% c("LIM_EST_OPT", "LIM_INF")) %>%
    count(source, target, r1 = round(r1, 4))
  expected <- expand_grid(
    source = c("LIM_EST_OPT", "LIM_INF"),
    target = names(MARGINAL_TARGET_MAP),
    r1 = round(TAX_RATES, 4)
  )
  if (nrow(counts) != nrow(expected) || any(counts$n != 1)) {
    stop("expected one row per source, target and tax rate in TAX_RATES")
  }

  df_marg <- df %>%
    filter(target %in% MARGINAL_TARGET_MAP, is.na(r1)) %>%
    mutate(
      target = names(MARGINAL_TARGET_MAP)[match(target, MARGINAL_TARGET_MAP)],
      x_pp = BASELINE_TAX * 100
    ) %>%
    add_target_label() %>%
    add_segment()

  # The marginal rows are copied into both segments so that the lines and
  # ribbons on either side meet at the baseline. The marginal point itself
  # keeps the neutral colour.
  df_marg_join <- bind_rows(
    df_marg %>% mutate(segment = "below"),
    df_marg %>% mutate(segment = "above")
  )

  est <- function(d) filter(d, source == "LIM_EST_OPT", pweight)
  list(
    est_long = bind_rows(est(df_disc), est(df_marg_join)) %>%
      pivot_longer_bounds(val = "value"),
    est_points = bind_rows(est(df_disc), est(df_marg)) %>%
      pivot_longer_bounds(val = "value"),
    ci = bind_rows(
      df_disc %>% filter(source == "LIM_INF"),
      df_marg_join %>% filter(source == "LIM_INF")
    )
  )
}

# ── Plot ──────────────────────────────────────────────────────────────────

build_plot <- function(d) {
  neutral <- unname(latte[["text"]])
  seg_colors <- c(
    below = palette[["green"]],
    above = palette[["red"]],
    marginal = neutral
  )
  # Minimum y range per panel
  ylim_df <- tibble(
    target_label = factor(
      target_labels[c("dicd", "dicd", "ddwl", "ddwl")],
      levels = target_labels
    ),
    x_pp = BASELINE_TAX * 100,
    value = c(0.7, 1.05, 0, 0.3)
  )
  hline_df <- tibble(
    target_label = factor("Incidence", levels = target_labels),
    yintercept = 1
  )
  annot_df <- tibble(
    target_label = factor(target_labels, levels = target_labels),
    x_pp = BASELINE_TAX * 100,
    y = c(1.03, 0.285)
  )

  p <- ggplot() +
    geom_blank(data = ylim_df, aes(x = x_pp, y = value)) +
    geom_ribbon(
      data = d$ci,
      aes(x = x_pp, ymin = lb, ymax = ub, fill = segment, group = segment),
      alpha = 0.12
    ) +
    geom_line(
      data = d$est_long,
      aes(
        x = x_pp,
        y = value,
        color = segment,
        group = interaction(bound, segment)
      ),
      linewidth = 0.6
    ) +
    geom_point(
      data = d$est_points,
      aes(x = x_pp, y = value, color = segment),
      size = 1.5,
      shape = 16
    ) +
    geom_hline(
      data = hline_df,
      aes(yintercept = yintercept),
      linetype = "dotted",
      color = neutral
    ) +
    geom_vline(xintercept = BASELINE_TAX * 100, color = neutral) +
    geom_text(
      data = annot_df,
      aes(x = x_pp, y = y, label = paste0(BASELINE_TAX * 100, "%")),
      hjust = -0.15,
      size = 3,
      inherit.aes = FALSE
    ) +
    facet_wrap(~target_label, ncol = 2, scales = "free_y") +
    scale_color_manual(values = seg_colors, guide = "none") +
    scale_fill_manual(values = seg_colors, guide = "none") +
    scale_x_continuous(breaks = seq(0, 20, by = 2), limits = c(0, 20)) +
    labs(x = "Tax rate (%)", y = "Bounds")

  applytheme(p, color = FALSE) +
    theme(
      text = element_text(family = ""),
      strip.background = element_blank(),
      axis.title.x = element_text(margin = margin(t = 10)),
      axis.title.y = element_text(margin = margin(r = 10))
    )
}

# ── CLI ───────────────────────────────────────────────────────────────────

args <- commandArgs(trailingOnly = TRUE)
fn <- args[1]
l_idx <- which(args == "--l")
if (is.na(fn) || length(l_idx) == 0 || is.na(args[l_idx + 1])) {
  stop("usage: Rscript R/retail-discrete-welfare-plot.R <retail_res_csv> --l <l>")
}
ell <- as.integer(args[l_idx + 1])

p <- build_plot(read_welfare_data(fn, ell))
outfn <- paste0(tools::file_path_sans_ext(fn), "_welfare_bc_l", ell, ".pdf")
ggsave_custom(outfn, p, width = 7.5, height = 3)
message(paste("Saved:", outfn))
