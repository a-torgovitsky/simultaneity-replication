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

# ──────────────────────────────────────────────────────────────────────
# Specification labels
# ──────────────────────────────────────────────────────────────────────
lab_base <- "Base"
lab_im <- "IM"
lab_bd <- "BD"
lab_bdim <- "BD, IM"

style_map <- tribble(
  ~spec    , ~linetype , ~color           ,
  lab_base , "solid"   , palette["peach"] ,
  lab_im   , "solid"   , palette["sky"]   ,
  lab_bd   , "solid"   , palette["green"] ,
  lab_bdim , "solid"   , palette["black"]
)

# ──────────────────────────────────────────────────────────────────────
# Apply labels to data
# ──────────────────────────────────────────────────────────────────────
dftrue <- df %>% filter(source == "True")

df <- df %>%
  filter(source != "True") %>%
  mutate(
    # nolint start
    spec = if_else(!IM & !BD, lab_base, NA),
    spec = if_else(IM & !BD, lab_im, spec),
    spec = if_else(!IM & BD, lab_bd, spec),
    spec = if_else(IM & BD, lab_bdim, spec)
    # nolint end
  )
df <- join_style_map(df, style_map)

p <- ggplot(df) +
  geom_line(aes(x = r, y = ub, color = spec)) +
  geom_line(
    data = dftrue,
    aes(x = r, y = ub),
    linetype = "dotted",
    show.legend = FALSE
  ) +
  scale_color_manual(values = setNames(style_map$color, style_map$spec)) +
  labs(
    x = "Tax rate",
    y = "Marginal excess burden",
    color = "Specification"
  )

# ──────────────────────────────────────────────────────────────────────
# Each line is named at its right end, so that the lines can be told
# apart without colour and no legend is needed
# ──────────────────────────────────────────────────────────────────────
ends <- bind_rows(
  df %>% mutate(spec = as.character(spec)),
  dftrue %>% mutate(spec = "True upper bound")
) %>%
  group_by(spec) %>%
  slice_max(r, n = 1) %>%
  ungroup()

p_paper <- p +
  geom_text(
    data = ends,
    aes(x = r, y = ub, label = spec),
    hjust = 0,
    nudge_x = .003,
    family = plot_family,
    size = 3
  ) +
  # room on the right for the names
  scale_x_continuous(expand = expansion(mult = c(.05, .17)))
p_paper <- applytheme(p_paper, color = FALSE) +
  theme(legend.position = "none")
ggsave_paper(fn1, p_paper)
