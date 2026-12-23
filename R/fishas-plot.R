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
lab_base <- "Base"
lab_im <- "IM"
lab_bd <- "BD"
lab_bs <- "BS"
lab_bdim <- "BD, IM"
lab_bsbd <- "BD, BS"
lab_bsim <- "IM, BS"
lab_bsbdim <- "BD, IM, BS"

style_map <- tribble(
  ~spec      , ~linetype , ~color           ,
  lab_base   , "dashed"  , palette["peach"] ,
  lab_im     , "dashed"  , palette["sky"]   ,
  lab_bd     , "dashed"  , palette["green"] ,
  lab_bdim   , "dashed"  , palette["black"] ,
  lab_bs     , "solid"   , palette["peach"] ,
  lab_bsim   , "solid"   , palette["sky"]   ,
  lab_bsbd   , "solid"   , palette["green"] ,
  lab_bsbdim , "solid"   , palette["black"]
)

# ──────────────────────────────────────────────────────────────────────
# Apply labels to data
# ──────────────────────────────────────────────────────────────────────
dftrue <- df %>% filter(source == "True")

df <- df %>%
  filter(source != "True") %>%
  mutate(
    # nolint start
    spec = if_else(!IM & !BD & !BS, lab_base, NA),
    spec = if_else(IM & !BD & !BS, lab_im, spec),
    spec = if_else(!IM & BD & !BS, lab_bd, spec),
    spec = if_else(!IM & !BD & BS, lab_bs, spec),
    spec = if_else(IM & BD & !BS, lab_bdim, spec),
    spec = if_else(!IM & BD & BS, lab_bsbd, spec),
    spec = if_else(IM & !BD & BS, lab_bsim, spec),
    spec = if_else(IM & BD & BS, lab_bsbdim, spec)
    # nolint end
  )
df <- df %>%
  pivot_longer_bounds() %>%
  join_style_map(style_map)

# ──────────────────────────────────────────────────────────────────────
# Plot all bounds at once
# ──────────────────────────────────────────────────────────────────────
generate_paper(
  df = df,
  dataraw = dataraw,
  dftrue = dftrue,
  style_map = style_map,
  fn1 = fn1
)
