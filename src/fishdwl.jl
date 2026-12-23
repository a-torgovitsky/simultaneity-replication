"""
    fishdwl(; qrange=(4, 12), grid_step=0.2, grid_max=0.20, oss=false) -> DataFrame

Compute marginal deadweight loss bounds across tax rates using fish market data.

Calculates bounds on marginal deadweight loss from taxation across different
tax rates and assumption sets in a DGP fitted to fish market data.

# Arguments
- `qrange=(4, 12)`: Quantity range constraints
- `grid_step=0.2`: Step size for tax rate grid
- `grid_max=0.20`: Maximum tax rate to evaluate

# Returns
- `DataFrame`: Results with columns for tax rate, assumption sets, and bounds

"""
function fishdwl(;
  qrange = (4, 12),
  grid_step = 0.2,
  grid_max = 0.20,
  oss = false,
)
  asm_dgp = [:EXC, :DSD, :LRF, :IM, :BD, :BS]
  dp, copr_dgp, db, modelargs = fishdgp(asm_dgp; qrange = qrange, oss = oss)

  # Define the bounds to be produced
  asm_sets = [[:BS], [:BS, :IM], [:BD, :BS], [:BD, :BS, :IM]]
  asm_sets = [vcat([:EXC, :DSD, :LRF], asm) for asm in asm_sets]
  taxgrid = 0:grid_step:grid_max

  results = DataFrame()
  tpdwl =
    (m, tax, asm) ->
      MarginalDeadweightLoss(m, tax, db.zsupp, asm; oss = oss, modelargs...)

  # Record true values in the DGP
  for tax in taxgrid
    tp = m -> tpdwl(m, tax, asm_dgp)
    truebds = compute_tp(tp, dp)
    row = (;
      r = tax,
      source = "True",
      ((a => true) for a in asm_dgp)...,
      lb = truebds[1],
      ub = truebds[2],
    )
    push!(results, row)
  end

  # Bounds for different sets of assumptions
  for asm in asm_sets
    dm = DiscreteModel(db, asm; oss = oss, modelargs...)
    check_dwl_singularity(dm, taxgrid; oss = oss, modelargs...)
    for tax in taxgrid
      tp = m -> tpdwl(m, tax, asm)
      r = bounds(dm, copr_dgp, tp; oss = oss)
      row = (;
        r = tax,
        source = "LP",
        ((a => (a in asm)) for a in asm_dgp)...,
        lb = r.bounds[1],
        ub = r.bounds[2],
      )
      push!(results, row)
    end
  end

  _record_ranges_fishas(results, modelargs)

  return results
end
export fishdwl
