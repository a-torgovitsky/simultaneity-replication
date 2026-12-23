"""
    fishweights(; qrange=(4, 12), oss=false) -> DataFrame

Compute demand slope distribution and IV weights using fish market data.

Generates data for constructing histograms of demand slope coefficients,
either raw or weighted to construct linear IV weights.

# Arguments
- `qrange=(4, 12)`: Quantity range constraints

# Returns
- `DataFrame`: Contains columns for slope, probability weights, and Wald weights
"""
function fishweights(; qrange = (4, 12), oss = false)
  asm = [:EXC, :DSD, :IM, :LD, :BD]
  dp, copr_dgp, db, modelargs = fishdgp(asm; qrange = qrange, oss = oss)

  dm = DiscreteModel(db, asm; modelargs...)
  tp = m -> SlopeOfDemandEqPrices(m; zidx0 = 1, zidx1 = 2)
  r = bounds(dm, copr_dgp, tp, oss = oss)

  dp = r.dp_at_bounds[:lb] # DiscreteModelParameter that achieves lower bound
  results = DataFrame(
    slope = [tp(m)[1] for m in dp.dm.db.m],
    pr = dp.pr,
    Δp = [m[2].p - m[1].p for m in dp.dm.db.m],
  )
  eΔp = sum(results[!, :Δp] .* results[!, :pr])
  results[!, :wald] = (results[!, :Δp] .* results[!, :pr]) / eΔp
  select!(results, Not(:Δp))
  return results
end
export fishweights
