library("tidyverse")
library("ggplot2")

# Catppuccin
latte <- c(
  rosewater = "#DC8A78",
  flamingo = "#DD7878",
  pink = "#EA76CB",
  mauve = "#8839EF",
  red = "#D20F39",
  maroon = "#E64553",
  peach = "#FE640B",
  yellow = "#DF8E1D",
  green = "#40A02B",
  teal = "#179299",
  sky = "#04A5E5",
  sapphire = "#209FB5",
  blue = "#1E66F5",
  lavender = "#7287FD",
  text = "#4C4F69",
  subtext1 = "#5C5F77",
  subtext0 = "#6C6F85",
  overlay2 = "#7C7F93",
  overlay1 = "#8C8FA1",
  overlay0 = "#9CA0B0",
  surface2 = "#ACB0BE",
  surface1 = "#BCC0CC",
  surface0 = "#CCD0DA",
  base = "#EFF1F5",
  mantle = "#E6E9EF",
  crust = "#DCE0E8",
  black = "#000000"
)

palette <- latte[c(
  "peach",
  "sky",
  "green",
  "blue",
  "yellow",
  "red",
  "pink",
  "black"
)]

# Default font family for plot text; a plot script can override it
plot_family <- "Times"

applytheme <- function(p, color = TRUE) {
  p <- p +
    theme_bw() +
    theme(
      legend.position = "bottom",
      legend.direction = "horizontal",
      text = element_text(family = plot_family),
      plot.background = element_rect(fill = "transparent", colour = NA),
      panel.background = element_rect(fill = "transparent", colour = NA),
      legend.background = element_rect(fill = "transparent", colour = NA),
      legend.box.background = element_rect(fill = "transparent", colour = NA),
    ) +
    theme(
      # Remove white space
      plot.title = element_blank(),
      plot.subtitle = element_blank(),
      plot.caption = element_blank(),
    )
  if (color) {
    p <- p +
      scale_color_manual(values = unname(palette)) +
      scale_fill_manual(values = unname(palette))
  }
  return(p)
}


source(here::here("R", "utils.R"))
source(here::here("R", "plot-common.R"))
