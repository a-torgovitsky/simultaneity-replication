sdlabs <- labs(
  x = "Log price",
  y = "Log quantity",
  color = "Specification",
  linetype = "Specification"
)

legend_right <- theme(
  legend.position = "right",
  legend.direction = "vertical",
  legend.box = "vertical",
  legend.justification = "top",
)

raw_data_scatter <- function(df, alpha) {
  geom_point(data = df, aes(x = p, y = q), alpha = alpha)
}

bounds_lines <- function(linewidth, xvar = p, yvar = q) {
  geom_line(
    aes(
      x = {{ xvar }},
      y = {{ yvar }},
      group = interaction(source, spec, bound),
      linetype = spec,
      color = spec
    ),
    linewidth = linewidth,
  )
}

# A marker shape per specification, so that the series can be told apart
# without colour
bounds_points <- function(size, xvar = p, yvar = q) {
  geom_point(
    aes(
      x = {{ xvar }},
      y = {{ yvar }},
      group = interaction(source, spec, bound),
      shape = spec,
      color = spec
    ),
    size = size,
    stroke = .5
  )
}

# The truth as it is drawn: one curve where it is a point, and both of its
# bounds where it is an interval
truth_curves <- function(df) {
  interval <- !isTRUE(all.equal(df$lb, df$ub))
  df %>%
    pivot_longer_bounds() %>%
    filter(interval | bound == "lb")
}

truth_line <- function(df, linewidth) {
  geom_line(
    data = truth_curves(df),
    aes(x = p, y = q, group = bound),
    linetype = "dotted",
    linewidth = linewidth
  )
}

# ──────────────────────────────────────────────────────────────────────
# Sizes and specs for the paper
# ──────────────────────────────────────────────────────────────────────
# On some systems cairo_pdf() only warns if it cannot open a device.
paper_pdf <- function(filename, ...) {
  previous <- dev.cur()
  cairo_pdf(filename = filename, ...)
  if (dev.cur() == previous) {
    stop(
      "R could not open a Cairo PDF device. ",
      "Check the Cairo libraries for this R installation.",
      call. = FALSE
    )
  }
}

ggsave_custom <- function(outfn, p, width, height) {
  # Check the new file before replacing an existing figure.
  tmp <- tempfile(tmpdir = dirname(outfn), fileext = ".pdf")
  on.exit(unlink(tmp), add = TRUE)
  ggsave(
    tmp,
    plot = p,
    device = paper_pdf,
    width = width,
    height = height
  )
  if (!isTRUE(file.size(tmp) > 0) || !file.rename(tmp, outfn)) {
    stop("Could not write the figure to ", outfn, call. = FALSE)
  }
  invisible(outfn)
}

w_paper <- 7.5 # also used to work out the panel size for tag placement
h_paper <- 3
ggsave_paper <- function(fn, p) {
  outfn <- make_outfn(fn)
  ggsave_custom(outfn, p, width = w_paper, height = h_paper)
}

# ──────────────────────────────────────────────────────────────────────
# Labels and tags that stay readable in black and white
# ──────────────────────────────────────────────────────────────────────
# A boxed label with black text and a border in the mapped colour. geom_label
# draws text and border in one colour, so a second, borderless label with
# black text is set just inside the first.
boxed_label <- function(data, mapping, size = 3.88, padding = 0.25, r = 0.15) {
  frame <- list(
    data = data,
    mapping = mapping,
    size = size,
    family = plot_family,
    fill = "white",
    label.padding = unit(padding, "lines"),
    label.r = unit(r, "lines"),
    label.size = 0.25,
    show.legend = FALSE
  )
  text <- frame
  text$mapping <- mapping[names(mapping) != "colour"]
  text$colour <- "black"
  text$label.padding <- unit(padding - 0.04, "lines")
  text$label.r <- unit(max(r - 0.04, 0), "lines")
  text$label.size <- 0
  list(do.call(geom_label, frame), do.call(geom_label, text))
}

# Where the tags go. Every curve gets its own tag, and a tag sits where its
# curve is farthest, on the page, from every other curve. So a curve that
# runs along another for part of its length is tagged where the two part.
# Curves that never get more than `same_within` inches apart cannot be told
# apart anywhere: their tags sit side by side on the common line, in order.
#
# curves:    one row per point with columns id (one per curve), spec, tag,
#            x, y. x and y are horizontal and vertical position on the page,
#            and rows are ordered along the curve.
# obstacles: other drawn lines that tags should keep clear of (id, x, y),
#            e.g. the dotted truth line.
# xlim/ylim: panel limits; panel: its width and height in inches. Together
#            they turn data units into distance on the page.
place_tags <- function(
  curves,
  xlim,
  ylim,
  panel,
  obstacles = NULL,
  same_within = 0.05,
  char = 0.05,
  box = c(0.07, 0.125),
  pad = 0.03,
  gap = 0.01
) {
  sx <- panel[1] / diff(xlim)
  sy <- panel[2] / diff(ylim)
  # Resample a curve at 0.02 in steps along its length, in page inches
  dense <- function(d) {
    x <- (d$x - xlim[1]) * sx
    y <- (d$y - ylim[1]) * sy
    s <- c(0, cumsum(sqrt(diff(x)^2 + diff(y)^2)))
    keep <- c(TRUE, diff(s) > 0)
    so <- seq(0, max(s), by = 0.02)
    list(x = approx(s[keep], x[keep], so)$y, y = approx(s[keep], y[keep], so)$y)
  }
  ids <- unique(curves$id)
  cs <- map(ids, ~ dense(filter(curves, id == .x)))
  obs <- list()
  if (!is.null(obstacles)) {
    obs <- map(unique(obstacles$id), ~ dense(filter(obstacles, id == .x)))
  }
  # near(a, b)$ab[i]: distance from point i of curve a to the nearest point
  # of curve b
  near <- function(a, b) {
    d2 <- outer(a$x, b$x, "-")^2 + outer(a$y, b$y, "-")^2
    list(ab = sqrt(apply(d2, 1, min)), ba = sqrt(apply(d2, 2, min)))
  }
  n <- length(cs)
  dist <- matrix(list(), n, n) # dist[[i, j]]: along curve i, distance to j
  apart <- matrix(0, n, n) # the most curves i and j ever separate (Hausdorff)
  for (i in seq_len(n - 1)) {
    for (j in (i + 1):n) {
      nb <- near(cs[[i]], cs[[j]])
      dist[[i, j]] <- nb$ab
      dist[[j, i]] <- nb$ba
      apart[i, j] <- apart[j, i] <- max(nb$ab, nb$ba)
    }
  }
  # Curves that never separate form one group (single linkage)
  grp <- seq_len(n)
  repeat {
    hit <- which(apart < same_within & outer(grp, grp, "!="), arr.ind = TRUE)
    if (nrow(hit) == 0) {
      break
    }
    grp[grp == max(grp[hit[1, ]])] <- min(grp[hit[1, ]])
  }
  info <- curves %>% distinct(id, spec, tag) %>% slice(match(ids, id))
  w <- char * max(nchar(info$tag)) + box[1] # room kept for every tag
  # A group's tags form a run along its first member (the rest are within
  # tolerance): each tag just clears the one before it.
  groups <- map(unique(grp), function(g) {
    m <- which(grp == g)
    m <- m[order(info$tag[m])]
    c1 <- cs[[m[1]]]
    np <- length(c1$x)
    clear <- do.call(
      pmin,
      c(
        map(setdiff(seq_len(n), m), ~ dist[[m[1], .x]]),
        map(obs, ~ near(c1, .x)$ab),
        list(rep(Inf, np))
      )
    )
    inside <- c1$x > w / 2 + pad &
      c1$x < panel[1] - w / 2 - pad &
      c1$y > box[2] / 2 + pad &
      c1$y < panel[2] - box[2] / 2 - pad
    # nxt[i]: the first point after i where a tag clears a tag at point i
    nxt <- map_int(seq_len(np), function(i) {
      j <- which(
        seq_len(np) > i &
          (abs(c1$x - c1$x[i]) >= w + gap | abs(c1$y - c1$y[i]) >= box[2] + gap)
      )
      if (length(j) == 0) NA_integer_ else j[1]
    })
    # run[i, ]: the points the tags take if the first of them is at point i
    run <- matrix(seq_len(np), np, length(m))
    for (j in seq_along(m)[-1]) {
      run[, j] <- nxt[run[, j - 1]]
    }
    # A run is as clear as its least clear tag
    score <- apply(run, 1, function(ix) {
      if (anyNA(ix) || !all(inside[ix])) -Inf else min(clear[ix])
    })
    list(m = m, run = run, score = score)
  })
  # Most constrained first, each group's tags go to the clearest spot not
  # already under a tag.
  placed <- tibble(x = numeric(), y = numeric())
  out <- list()
  for (i in order(map_dbl(groups, ~ max(.x$score)))) {
    g <- groups[[i]]
    c1 <- cs[[g$m[1]]]
    free <- map_lgl(seq_along(c1$x), function(j) {
      !any(
        abs(c1$x[j] - placed$x) < w + pad &
          abs(c1$y[j] - placed$y) < box[2] + pad
      )
    })
    open <- apply(g$run, 1, function(ix) !anyNA(ix) && all(free[ix]))
    k <- which.max(if_else(open, g$score, -Inf))
    at <- g$run[k, ]
    at <- at[!is.na(at)]
    # Numbers read left to right along the run, or top to bottom if it is
    # closer to vertical
    across <- diff(range(c1$x[at])) >= diff(range(c1$y[at]))
    at <- at[if (across) order(c1$x[at]) else order(-c1$y[at])]
    for (j in seq_along(at)) {
      # each tag goes on its own curve, at the point nearest its place
      own <- cs[[g$m[j]]]
      o <- which.min((own$x - c1$x[at[j]])^2 + (own$y - c1$y[at[j]])^2)
      placed <- add_row(placed, x = own$x[o], y = own$y[o])
      out[[length(out) + 1]] <- tibble(
        id = ids[g$m[j]],
        spec = info$spec[g$m[j]],
        label = as.character(info$tag[g$m[j]]),
        x = own$x[o] / sx + xlim[1],
        y = own$y[o] / sy + ylim[1]
      )
    }
  }
  bind_rows(out)
}

# Width and height, in inches, of the plotting panel of a single-panel plot
# saved at the given size: the page minus everything of fixed size around it.
# Measured on a cairo device, as in ggsave_custom(), so that text is sized
# in the fonts the plot is saved with.
panel_inches <- function(p, width, height) {
  tmp <- tempfile(fileext = ".pdf")
  paper_pdf(tmp, width = width, height = height)
  on.exit({
    dev.off()
    unlink(tmp)
  })
  gt <- ggplotGrob(p)
  c(
    width - sum(grid::convertWidth(gt$widths, "in", valueOnly = TRUE)),
    height - sum(grid::convertHeight(gt$heights, "in", valueOnly = TRUE))
  )
}

# Tags for the paper plots, which map x = p and y = q and then flip. Each tag
# takes the colour of its curve.
tag_layers <- function(tags) {
  boxed_label(
    tags,
    aes(x = p, y = q, label = label, color = spec),
    size = 2.3,
    padding = 0.09,
    r = 0.06
  )
}

# ──────────────────────────────────────────────────────────────────────
# Shared paper plot generation function
# ──────────────────────────────────────────────────────────────────────
# Each legend entry is numbered and each curve carries its number, so the
# curves can be told apart without colour. `df_tags` is the data the tags are
# placed from, when it should differ from the data that is drawn.
generate_paper <- function(
  df,
  dataraw,
  dftrue,
  style_map,
  fn1,
  df_tags = df
) {
  n <- nrow(style_map)
  # Figure spaces keep one-digit numbers aligned with two-digit ones
  keyed <- paste0(
    str_pad(seq_len(n), nchar(n), pad = " "),
    " ",
    style_map$spec
  )
  # The same limits ggplot would pick, fixed so that tags can be placed
  plim <- scales::expand_range(range(df$p, dataraw$p), mul = 0.05)
  qlim <- scales::expand_range(range(df$q, dataraw$q), mul = 0.05)

  p <- ggplot(df) +
    raw_data_scatter(dataraw, alpha = 0.05) +
    bounds_lines(linewidth = .5) +
    truth_line(dftrue, linewidth = .5) +
    scale_color_manual(
      values = setNames(style_map$color, style_map$spec),
      labels = keyed
    ) +
    scale_linetype_manual(
      values = setNames(style_map$linetype, style_map$spec),
      labels = keyed
    ) +
    sdlabs +
    coord_flip(xlim = plim, ylim = qlim, expand = FALSE) +
    guides(
      color = guide_legend(
        title = "Specification",
        override.aes = list(size = 1.2),
        nrow = nrow(style_map)
      ),
      linetype = guide_legend(title = "Specification", nrow = nrow(style_map))
    )

  p <- applytheme(p, color = FALSE)
  p <- p + legend_right

  tags <- place_tags(
    curves = df_tags %>%
      arrange(spec, bound, p) %>%
      transmute(
        id = paste(spec, bound),
        spec,
        tag = as.integer(spec),
        x = q,
        y = p
      ),
    obstacles = truth_curves(dftrue) %>%
      transmute(id = paste("truth", bound), x = q, y = p),
    xlim = qlim,
    ylim = plim,
    panel = panel_inches(p, w_paper, h_paper)
  ) %>%
    rename(q = x, p = y)

  ggsave_paper(fn1, p + tag_layers(tags))
}
