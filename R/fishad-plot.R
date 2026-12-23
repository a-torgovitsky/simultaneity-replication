#!/usr/bin/env Rscript

source(here::here("R", "setup.R"))
# The paper sets this figure in Roboto
plot_family <- "Roboto"

# ──────────────────────────────────────────────────────────────────────
# Load data from command line arguments
# ──────────────────────────────────────────────────────────────────────
args <- commandArgs(trailingOnly = TRUE)
fn1 <- args[1]
fn2 <- args[2]
df <- read_csv(fn1)
dataraw <- read_csv(fn2)

# ──────────────────────────────────────────────────────────────────────
# Specification labels
# ──────────────────────────────────────────────────────────────────────
lab_np_only <- "NP"
lab_np_manski <- "NP: DSD (Manski)"
lab_np_dsd <- "NP: DSD"
lab_np_im <- "NP: IM"
lab_np_dsdim <- "NP: DSD, IM"
lab_lin_dsd <- "Lin: DSD"
lab_lin_im <- "Lin: IM"
lab_lin_dsdim <- "Lin: DSD, IM"
lab_lin_dsdbd <- "Lin: DSD, BD"
lab_lin_dsdimbd <- "Lin: DSD, BD, IM"

style_map <- tribble(
  ~spec           , ~linetype , ~color           ,
  lab_np_only     , "dashed"  , palette["pink"]  ,
  lab_np_im       , "dashed"  , palette["sky"]   ,
  lab_np_manski   , "dashed"  , palette["blue"]  ,
  lab_np_dsd      , "dashed"  , palette["green"] ,
  lab_np_dsdim    , "dashed"  , palette["peach"] ,
  lab_lin_dsd     , "solid"   , palette["green"] ,
  lab_lin_im      , "solid"   , palette["sky"]   ,
  lab_lin_dsdim   , "solid"   , palette["peach"] ,
  lab_lin_dsdbd   , "solid"   , palette["blue"]  ,
  lab_lin_dsdimbd , "solid"   , palette["black"]
)

# ──────────────────────────────────────────────────────────────────────
# Apply labels to data
# ──────────────────────────────────────────────────────────────────────
dftrue <- df %>% filter(source == "True")

df <- df %>%
  filter(source %in% c("Manski", "LP")) %>%
  mutate(
    # nolint start
    spec = if_else(!LD & !DSD & !IM, lab_np_only, NA),
    spec = if_else(!LD & DSD & !IM, lab_np_dsd, spec),
    spec = if_else(!LD & !DSD & IM, lab_np_im, spec),
    spec = if_else(!LD & DSD & IM, lab_np_dsdim, spec),
    spec = if_else(source == "Manski", lab_np_manski, spec),
    spec = if_else(LD & DSD & !IM, lab_lin_dsd, spec),
    spec = if_else(LD & !DSD & IM, lab_lin_im, spec),
    spec = if_else(LD & DSD & IM, lab_lin_dsdim, spec),
    spec = if_else(LD & DSD & BD, lab_lin_dsdbd, spec),
    spec = if_else(LD & DSD & IM & BD, lab_lin_dsdimbd, spec)
    # nolint end
  )
df <- df %>%
  pivot_longer_bounds() %>%
  join_style_map(style_map)
# Tags are placed from the curves as computed, before the NP curve is offset
# for drawing, so that NP and NP: IM are recognized as the same line
df_tags <- df
# NP and NP: IM are the same lines (the prior bounds); offset NP along them so
# both dash patterns show
df <- df %>%
  mutate(
    p = if_else(spec == lab_np_only, p + .05, p)
  )

# ──────────────────────────────────────────────────────────────────────
# Plot all bounds at once
# ──────────────────────────────────────────────────────────────────────
generate_paper(
  df = df,
  dataraw = dataraw,
  dftrue = dftrue,
  style_map = style_map,
  fn1 = fn1,
  df_tags = df_tags
)
