"""
    fishad(; grid_step=0.5, qrange=(4,12), oss=false) -> (DataFrame, ConditionalProbability)

Estimate bounds on average demand function in the fish market.

Computes identification bounds for the demand function Q^d(p) at a grid of prices
under various combinations of identifying assumptions. Compares results from:
1. True values (from fitted DGP)
2. Linear programming bounds under different assumption sets
3. Manski's nonparametric bounds

# Arguments
- `grid_step`: Step size for price grid (default: 0.5)
- `qrange`: Quantity bounds for analysis (default: (4,12))

# Returns
- `DataFrame`: Bounds for each price point and assumption combination
- `ConditionalProbability`: Conditional probability object used in estimation
"""
function fishad(; grid_step = 0.5, qrange = (4, 12), oss = false)
  asm_dgp = [:EXC, :DSD, :IM, :LD, :BD]
  dp, copr_dgp, db, modelargs = fishdgp(asm_dgp; qrange = qrange, oss = oss)

  # Define the bounds to be produced
  asm_sets = [
    Symbol[],
    [:DSD],
    [:IM],
    [:DSD, :IM],
    [:DSD, :LD],
    [:IM, :LD],
    [:DSD, :IM, :LD],
    [:DSD, :LD, :BD],
    [:DSD, :IM, :LD, :BD],
  ]
  asm_sets = [vcat([:EXC], asm) for asm in asm_sets]
  pgrid = modelargs[:prange][1]:grid_step:modelargs[:prange][2]

  results = DataFrame()
  tpad = (m, p, asm) -> LevelOfDemand(m, p, asm; qbounds = modelargs[:qbounds])

  # Record true values in the DGP
  for p in pgrid
    tp = m -> tpad(m, p, asm_dgp)
    truebds = compute_tp(tp, dp)
    row = (;
      p = p,
      source = "True",
      ((a => true) for a in asm_dgp)...,
      lb = truebds[1],
      ub = truebds[2],
    )
    push!(results, row)
  end

  # Bounds for different sets of assumptions
  for asm in asm_sets, p in pgrid
    dm = DiscreteModel(db, asm; modelargs...)
    tp = m -> tpad(m, p, asm)
    r = bounds(dm, copr_dgp, tp; oss = oss)
    row = (;
      p = p,
      source = "LP",
      ((a => (a in asm)) for a in asm_dgp)...,
      lb = r.bounds[1],
      ub = r.bounds[2],
    )
    push!(results, row)
  end

  # Add on Manski's bounds
  manski_asm = [:DSD, :EXC]
  for p in pgrid
    ibds, _ = manski_ad(copr_dgp, p; qbounds = qrange)
    row = (;
      p = p,
      source = "Manski",
      ((a => (a in manski_asm)) for a in asm_dgp)...,
      lb = ibds[1],
      ub = ibds[2],
    )
    push!(results, row)
  end

  _record_range(results, :BD, modelargs[:qrange], "qrange")
  _record_range(results, :BD, modelargs[:prange], "prange")

  return results, copr_dgp
end
export fishad
