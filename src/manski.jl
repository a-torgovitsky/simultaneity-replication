"""
    manski_ad(copr::ConditionalProbability, p::Real; qbounds=(-Inf, Inf)) -> Tuple{NamedTuple, DataFrame}

Compute Manski bounds on average demand at a price point across instrument values.

Calculates bounds on E[Q^d(p)] using the intersection of bounds computed
separately for each instrument value, following Manski (1997).

# Arguments
- `copr::ConditionalProbability`: Conditional probability object
- `p::Real`: Price at which to evaluate demand
- `qbounds=(-Inf, Inf)`: Prior bounds on quantity range

# Returns
- Tuple of (intersection bounds, DataFrame with bounds by instrument value)

# Throws
- `ArgumentError`: If X variables present or multiple Z variables
"""
function manski_ad(
  copr::ConditionalProbability,
  p::Real;
  qbounds::Tuple{Real,Real} = (-Inf, Inf),
)
  _check_range(qbounds, "qbounds")

  if xdim(copr.supp) > 0
    throw(ArgumentError("manski_ad supports no covariates"))
  end

  zvals = unique(Z(copr.supp))
  if ncol(zvals) > 1
    throw(ArgumentError("manski_ad supports exactly one instrument"))
  end

  f(q) = q
  function bds(i)
    target = zvals[i, 1]
    zcol = Z(copr.supp)[:, 1]
    idxs = findall(zcol .== target)
    suppz = Data(copr.supp.df[idxs, :])
    coprz = ConditionalProbability(suppz, copr.pr[idxs])
    lb, ub = manski_dparam(coprz, f, p; fbounds = f.(qbounds))
    return DataFrame(zidx = i, lb = lb, ub = ub)
  end

  df = vcat([bds(i) for i = 1:nrow(zvals)]...)
  ibds = (lb = maximum(df.lb), ub = minimum(df.ub))
  srow = DataFrame(zidx = "Int", lb = ibds.lb, ub = ibds.ub)

  return ibds, vcat(srow, df)
end

"""
    manski_dparam(copr::ConditionalProbability, f::Function, peval::Real; fbounds=(-Inf, Inf)) -> Tuple{Float64, Float64}

Compute Manski D-parameter bounds for a transformation of demand.

Calculates bounds on E[f(Q^d(peval))] where f is either monotonically
increasing or decreasing, following Manski (1997).

# Arguments
- `copr::ConditionalProbability`: Conditional probability (single z/x value)
- `f::Function`: Monotonic transformation function
- `peval::Real`: Price at which to evaluate demand
- `fbounds=(-Inf, Inf)`: Prior bounds on f(q)

# Returns
- `Tuple{Float64, Float64}`: Lower and upper bounds on E[f(Q^d(peval))]

# Throws
- `ArgumentError`: If f is neither increasing nor decreasing, or if probabilities don't sum to 1
"""
function manski_dparam(
  copr::ConditionalProbability,
  f::Function,
  peval::Real;
  fbounds::Tuple{Real,Real} = (-Inf, Inf),
)
  _check_range(fbounds, "fbounds")

  if !isapprox(sum(copr.pr), 1.0)
    throw(
      ArgumentError(
        "copr must have a single value of z (probabilities summing to 1)",
      ),
    )
  end

  df = DataFrame(q = q(copr.supp), p = p(copr.supp), pr = copr.pr)

  # Determine whether f is increasing, decreasing, or ambiguous
  sort!(df, :q)
  df[!, :fq] = f.(df[!, :q])

  if all(diff(df[!, :fq]) .>= 0)
    incr = true
  elseif all(diff(df[!, :fq]) .<= 0)
    incr = false
  else
    throw(ArgumentError("f is neither increasing nor decreasing"))
  end

  lower_obs = sum(df[!, :fq] .* (peval .<= df[!, :p]) .* df[!, :pr])
  upper_obs = sum(df[!, :fq] .* (peval .>= df[!, :p]) .* df[!, :pr])
  pr_gt = sum((peval .> df[!, :p]) .* df[!, :pr])
  pr_lt = sum((peval .< df[!, :p]) .* df[!, :pr])
  if incr
    lb = lower_obs + fbounds[1] * pr_gt
    ub = upper_obs + fbounds[2] * pr_lt
  else
    lb = upper_obs + fbounds[1] * pr_lt
    ub = lower_obs + fbounds[2] * pr_gt
  end
  return (lb, ub)

end
export manski_dparam
