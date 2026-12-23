"""
    fishnpasd(; oss::Bool = false) -> DataFrame

Compute bounds on the nonparametric average slope of demand in the fish market.

This function estimates bounds on the average slope of demand across market types
under various combinations of identifying assumptions. It compares results from:
1. Empirical distribution (raw data)
2. Fitted distribution (DGP satisfying all assumptions)
3. Wald estimand for comparison

# Returns
- `DataFrame`: Results with columns for assumption combinations, bounds, and Wald estimates

# Assumptions
- `EXC`: Exclusion restriction (always included)
- `DSD`: Downward sloping demand
- `IM`: Instrument monotonicity

# Notes
Computes the average slope between equilibrium prices: [Q^d(P(z₁)) - Q^d(P(z₀))] / [P(z₁) - P(z₀)]
where z₀, z₁ are different instrument values.
"""
function fishnpasd(; oss::Bool = false)
  data = fish_data()
  copr = ConditionalProbability(data)
  db = DiscreteBasis(copr)

  imorder = get_imorder(copr, db.zsupp)
  asm_full = [:EXC, :DSD, :IM]
  asm_sets = [Symbol[], [:DSD], [:IM], [:DSD, :IM]]
  asm_sets = [vcat([:EXC], asm) for asm in asm_sets]

  tp = m -> SlopeOfDemandEqPrices(m; zidx0 = 1, zidx1 = 2)
  results = DataFrame()

  # Bounds under the empirical distribution
  wald_data = Wald(copr)
  for asm in asm_sets
    dm = DiscreteModel(db, asm; imorder = imorder)
    r = bounds(dm, copr, tp; oss = oss)
    row = (;
      source = "Empirical",
      ((a => (a in asm)) for a in asm_full)...,
      lb = r.bounds[1],
      ub = r.bounds[2],
      wald = wald_data,
    )
    push!(results, row)
  end

  # Bounds under a distribution fit to the data under all of the assumptions
  dp = fitmodel(copr, asm_full; imorder = imorder, oss = oss)
  copr = ConditionalProbability(dp)
  db = DiscreteBasis(copr)
  wald = Wald(copr)
  for asm in asm_sets
    dm = DiscreteModel(db, asm; imorder = imorder)
    r = bounds(dm, copr, tp; oss = oss)
    row = (;
      source = "Fit",
      ((a => (a in asm)) for a in asm_full)...,
      lb = r.bounds[1],
      ub = r.bounds[2],
      wald = wald,
    )
    push!(results, row)
  end
  sort!(results, [:source, :IM, :DSD])
  return results
end
export fishnpasd

function fishnpasd_maketable(results, resultsdir)
  _table_runner(_fishnpasd_table, results, joinpath(resultsdir, "fishnpasd.tex"))
  sfn = joinpath(resultsdir, "fishnpasd-view.tex")
  _table_runner(_fishnpasd_table, results, sfn, standalone = :center)
  compile_latex(sfn)
end

function _fishnpasd_table(results::DataFrame, io::IO)
  has_wald = ("wald" ∈ names(results))

  # Column spec: r (row label) + 4 models + optional final Wald col
  println(io, "\\begin{tabular}{r" * "c"^4 * (has_wald ? "c" : "") * "}")
  println(io, "\\toprule")

  # Header
  header = [" "]
  append!(
    header,
    ["\\textbf{(1)}", "\\textbf{(2)}", "\\textbf{(3)}", "\\textbf{(4)}"],
  )
  if has_wald
    push!(header, "\\textbf{Wald}")
  end
  println(io, join(header, " & ") * " \\\\")
  println(io, "\\midrule")

  # Row 1: Empirical bounds
  row = String["Empirical distribution"]
  for i = 1:4
    lb, ub = results[i, :lb], results[i, :ub]
    entry =
      (isnan(lb) || isnan(ub)) ? "\$\\emptyset\$" :
      @sprintf("\$[%.2f,~%.2f]\$", lb, ub)
    push!(row, entry)
  end
  if has_wald
    push!(row, @sprintf("\$%.2f\$", results[1, :wald]))
  end
  println(io, join(row, " & ") * " \\\\")

  # Row 2: Fit distribution bounds
  row = String["Fit distribution"]
  for i = 1:4
    lb, ub = results[4+i, :lb], results[4+i, :ub]
    entry =
      (isnan(lb) || isnan(ub)) ? "\$\\emptyset\$" :
      @sprintf("\$[%.2f,~%.2f]\$", lb, ub)
    push!(row, entry)
  end
  if has_wald
    push!(row, @sprintf("\$%.2f\$", results[5, :wald]))
  end
  println(io, join(row, " & ") * " \\\\")

  println(io, "\\midrule")

  # Instrument monotonicity
  row = String["Instrument monotonicity"]
  for i = 1:4
    push!(row, results[i, :IM] ? "\\checkmark" : "")
  end
  if has_wald
    push!(row, "")
  end
  println(io, join(row, " & ") * " \\\\")

  # Downward-sloping demand
  row = String["Downward-sloping demand"]
  for i = 1:4
    push!(row, results[i, :DSD] ? "\\checkmark" : "")
  end
  if has_wald
    push!(row, "")
  end
  println(io, join(row, " & ") * " \\\\")

  println(io, "\\bottomrule")
  println(io, "\\end{tabular}")
end

