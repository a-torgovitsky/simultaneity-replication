#!/usr/bin/env Rscript

source(here::here("R", "setup.R"))
# The paper sets this figure in Roboto
plot_family <- "Roboto"

# ──────────────────────────────────────────────────────────────────────
# Load data from command line arguments
# ──────────────────────────────────────────────────────────────────────
args <- commandArgs(trailingOnly = TRUE)
fn1 <- args[1]
df <- read_csv(fn1)

df %>%
  filter(pr > 1e-15) %>%
  pivot_longer(
    cols = c("pr", "wald"),
    names_to = "type",
    values_to = "weight"
  ) %>%
  mutate(
    type = if_else(type == "pr", "Population", "Linear IV")
  ) -> df

means <- df %>%
  group_by(type) %>%
  summarize(
    weighted_mean = sum(slope * weight) / sum(weight),
    .groups = "drop"
  ) %>%
  mutate(
    label = case_when(
      type == "Population" ~ "Population Average",
      type == "Linear IV" ~ "Linear IV Estimand"
    ),
    y = case_when(
      type == "Population" ~ .45,
      type == "Linear IV" ~ .37
    ),
  )

# Only the population density is filled, and each density shares a line
# pattern with its mean, so the two stay apart in black and white
p <- ggplot(df, aes(x = slope)) +
  geom_density(
    data = df %>% filter(type == "Population"),
    aes(weight = weight),
    fill = palette[["sky"]],
    alpha = 0.3,
    color = NA
  ) +
  geom_density(
    aes(weight = weight, color = type, linetype = type),
    fill = NA,
    linewidth = .9
  ) +
  geom_vline(
    data = means,
    aes(xintercept = weighted_mean, color = type, linetype = type),
    linewidth = 1,
    show.legend = FALSE
  ) +
  boxed_label(
    means,
    aes(x = weighted_mean, y = y, label = label, color = type)
  ) +
  scale_linetype_manual(
    values = c("Population" = "solid", "Linear IV" = "42")
  ) +
  labs(
    x = "Slope of demand",
    y = "Weights (smoothed)",
    color = "Weights",
    linetype = "Weights"
  )

# ──────────────────────────────────────────────────────────────────────
# No legend: the labels on the plot are sufficient
# ──────────────────────────────────────────────────────────────────────
p <- applytheme(p, color = TRUE) +
  theme(legend.position = "none")
ggsave_paper(fn1, p)
