"""
    fishas(; grid_step=1, qrange=(4, 12), oss=false) -> (DataFrame, ConditionalProbability)

Compute supply level bounds across a price grid using fish market data.

Applies eight different sets of assumptions to bound average supply at different
price points in a DGP fitted to fish market data.

# Arguments
- `grid_step=1`: Step size for price grid
- `qrange=(4, 12)`: Quantity range constraints

# Returns
- `DataFrame`: Results with columns for price, assumption sets, and bounds
- `ConditionalProbability`: Conditional probability object used in estimation
"""
function fishas(; grid_step = 1, qrange = (4, 12), oss = false)
  asm_dgp = [:EXC, :DSD, :LRF, :IM, :BD, :BS]
  dp, copr_dgp, db, modelargs = fishdgp(asm_dgp; qrange = qrange, oss = oss)

  # Define the bounds to be produced
  asm_sets = [
    Symbol[],
    [:IM],
    [:BD],
    [:BS],
    [:IM, :BD],
    [:IM, :BS],
    [:BD, :BS],
    [:IM, :BD, :BS],
  ]
  asm_sets = [vcat([:EXC, :DSD, :LRF], asm) for asm in asm_sets]
  pgrid = modelargs[:prange][1]:grid_step:modelargs[:prange][2]

  results = DataFrame()
  zeval = 0.0
  tpas =
    (m, p, asm) ->
      LevelOfSupply(m, p, zeval, db.zsupp, asm; oss = oss, modelargs...)

  # Record true value in the DGP
  for p in pgrid
    tp = m -> tpas(m, p, asm_dgp)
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
    dm = DiscreteModel(db, asm; oss = oss, modelargs...)
    tp = m -> tpas(m, p, asm)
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

  _record_ranges_fishas(results, modelargs)

  return results, copr_dgp
end
export fishas

function _record_ranges_fishas(results, modelargs)
  _record_range(results, :LRF, modelargs[:qbounds], "qbounds")
  _record_range(results, [:BD, :BS], modelargs[:qrange], "qrange")
  _record_range(results, [:BD, :BS], modelargs[:prange], "prange")
end
