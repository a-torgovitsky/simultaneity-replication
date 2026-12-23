"""
    SlopeOfDemandEqPrices(m::MarketType; zidx0=nothing, zidx1=nothing) -> Tuple{Float64, Float64}

Compute the slope of demand between two equilibrium price points.

Calculates [Q^d(P(zidx1)) - Q^d(P(zidx0))] / [P(zidx1) - P(zidx0)]
where zidx are indices for instrument values in the market type.

# Arguments
- `m::MarketType`: Market type containing equilibrium pairs
- `zidx0=nothing`: Index of first instrument value (default: 1)
- `zidx1=nothing`: Index of second instrument value (default: 2)

# Returns
- `Tuple{Float64, Float64}`: Lower and upper bounds (equal for point identification)
"""
function SlopeOfDemandEqPrices(m::MarketType; zidx0 = nothing, zidx1 = nothing)
  if isnothing(zidx0) || isnothing(zidx1)
    zidx0 = 1
    zidx1 = 2
  end

  Δq = m[zidx1].q - m[zidx0].q
  Δp = m[zidx1].p - m[zidx0].p

  if Δp == 0
    exc = Exclusion(m)
    if exc
      @assert isapprox(Δq, 0.0)
      t = 0.0
    else
      t = NaN
    end
  else
    t = Δq / Δp
  end
  return (t, t)
end
export SlopeOfDemandEqPrices

"""
    LevelOfDemand(m::MarketType, p::Real, asm::Vector{Symbol}; qbounds=(-Inf, Inf)) -> Tuple{Float64, Float64}

Compute bounds on demand level Q^d(p) at a given price.

Uses either linear demand extrapolation (if :LD in assumptions) or
nonparametric Manski-style bounds based on equilibrium observations.

# Arguments
- `m::MarketType`: Market type with equilibrium pairs
- `p::Real`: Price at which to evaluate demand
- `asm::Vector{Symbol}`: Vector of assumption symbols (e.g., [:LD, :DSD])
- `qbounds`: Prior bounds on quantity range

# Returns
- `Tuple{Float64, Float64}`: Lower and upper bounds on demand level
"""
function LevelOfDemand(
  m::MarketType,
  p::Real,
  asm::Vector{Symbol};
  qbounds::Tuple{Real,Real} = (-Inf, Inf),
)
  _check_range(qbounds, "qbounds")
  dz = length(m)
  if !(:LD in asm)
    df = DataFrame([
      (
        _pointwise_demand_bound(
          p,
          m[zidx].p,
          m[zidx].q,
          (:DSD in asm),
          qbounds,
        )...,
        zidx = zidx,
      ) for zidx = 1:dz
    ])
    return (maximum(df[!, :lb]), minimum(df[!, :ub]))
  else
    slope = get_constant_slope(m)
    @assert !isnan(slope)
    intercept = m[1].q - slope * m[1].p
    t = intercept + p * slope
    # Cap the linear extrapolation at qbounds
    t = max.(min.(t, qbounds[2]), qbounds[1])
    return (t, t)
  end
end
export LevelOfDemand

"""
    _pointwise_demand_bound(peval::Real, p::Real, q::Real, dsd::Bool, qbounds::Tuple{Real,Real}) -> NamedTuple

Compute Manski-style bounds on demand at a point using one equilibrium observation.

Bounds Q^d(peval) given an equilibrium observation (p,q) and prior quantity bounds.
Results depend on whether downward-sloping demand is assumed (Manski 1997).

# Arguments
- `peval::Real`: Price at which to bound demand
- `p::Real`: Observed equilibrium price
- `q::Real`: Observed equilibrium quantity
- `dsd::Bool`: Whether downward-sloping demand is assumed
- `qbounds::Tuple{Real,Real}`: Prior bounds on quantity

# Returns
- `NamedTuple{(:lb, :ub), Tuple{Float64, Float64}}`: Lower and upper bounds
"""
function _pointwise_demand_bound(
  peval::Real,
  p::Real,
  q::Real,
  dsd::Bool,
  qbounds::Tuple{Real,Real},
)
  if dsd
    lb = (peval <= p) * q + (peval > p) * qbounds[1]
    ub = (peval >= p) * q + (peval < p) * qbounds[2]
  else
    lb = qbounds[1]
    ub = qbounds[2]
  end
  return (lb = lb, ub = ub)

end
export _pointwise_demand_bound

"""
    LevelOfSupply(m::MarketType, p::Real, z::Real, zsupp::Vector{<:Real}, asm::Vector{Symbol}; kwargs...) -> Tuple{Float64, Float64}

Compute bounds on supply level Q^s(p,z) at given price and instrument value.

Solves constrained optimization problems to find the range of supply quantities
consistent with the equilibrium observations and assumptions.

# Arguments
- `m::MarketType`: Market type with equilibrium pairs
- `p::Real`: Price at which to evaluate supply
- `z::Real`: Instrumental variable value
- `zsupp::Vector{<:Real}`: Support of instrumental variable
- `asm::Vector{Symbol}`: Vector of assumption symbols
- `kwargs...`: Additional arguments (qbounds, prange, qrange, imorder)

# Returns
- `Tuple{Float64, Float64}`: Lower and upper bounds on supply level
"""
function LevelOfSupply(
  m::MarketType,
  p::Real,
  z::Real,
  zsupp::Vector{<:Real},
  asm::Vector{Symbol};
  oss::Bool = false,
  kwargs...,
)
  imorder = _extract_imorder(asm; kwargs...)
  prange, qrange = _extract_ranges(asm; kwargs...)

  if haskey(kwargs, :qbounds)
    qbounds = kwargs[:qbounds]
  else
    @warn "qbounds not found in kwargs, setting it to infinite"
    qbounds = (-Inf, Inf)
  end

  if any(isinf.(qbounds))
    @warn "qbounds set to infinite, expect trivial bound for LevelOfSupply"
  end

  jm, gp = _constrained_supply_problem(
    m;
    zsupp = zsupp,
    prange = prange,
    qrange = qrange,
    im = (:IM in asm),
    imorder = imorder,
    oss = oss,
  )
  for i = 1:length(zsupp)
    if isfinite(qbounds[1])
      @constraint(jm, gp.b1 + gp.bz * zsupp[i] + gp.bp * p >= qbounds[1])
    end
    if isfinite(qbounds[2])
      @constraint(jm, gp.b1 + gp.bz * zsupp[i] + gp.bp * p <= qbounds[2])
    end
  end
  @objective(jm, Min, gp.b1 + gp.bz * z + gp.bp * p)
  v = minmax_safe(jm)
  return (v.min, v.max)
end
export LevelOfSupply

"""
    MarginalDeadweightLoss(m::MarketType, basetax::Real, zsupp::Vector{<:Real}, asm::Vector{Symbol}; kwargs...) -> Tuple{Float64, Float64}

Compute bounds on marginal deadweight loss from taxation relative to revenue.

Calculates the welfare loss from a marginal change in tax from the base tax rate.
Requires linear reduced form to be valid.

# Arguments
- `m::MarketType`: Market type with equilibrium pairs
- `basetax::Real`: Base tax rate for marginal analysis
- `zsupp::Vector{<:Real}`: Support of instrumental variable
- `asm::Vector{Symbol}`: Vector of assumption symbols
- `kwargs...`: Additional arguments for supply slope computation

# Returns
- `Tuple{Float64, Float64}`: Lower and upper bounds on marginal DWL
"""
function MarginalDeadweightLoss(
  m::MarketType,
  basetax::Real,
  zsupp::Vector{<:Real},
  asm::Vector{Symbol} = Symbol[];
  oss::Bool = false,
  kwargs...,
)

  sd = SlopeOfDemandEqPrices(m)
  @assert sd[1] == sd[2] # SlopeOfDemandEqPrices returns a point
  sd = -1 * sd[1] # To match formula in the paper where we have B^d_p >= 0
  # A type can have equal quantities, so B^d_p = 0. Then r * bd * bs = 0 for
  # every supply slope bs, and the denominator is positive for every bs > 0, so
  # the marginal DWL is 0. The supply slope bounds can include bs = 0, where
  # _mdwl would divide 0 by 0.
  sd == 0 && return (0.0, 0.0)
  sslb, ssub = SlopeOfSupply(m, zsupp, asm; oss = oss, kwargs...)

  dwllb = _mdwl(sd, sslb, basetax)
  dwlub = _mdwl(sd, ssub, basetax)

  return (dwllb, dwlub)
end
export MarginalDeadweightLoss

"""
    SlopeOfSupply(m::MarketType, zsupp::Vector{<:Real}, asm::Vector{Symbol}; kwargs...) -> Tuple{Float64, Float64}

Compute bounds on the supply slope parameter.

Finds the range of supply slope (∂Q^s/∂p) consistent with equilibrium
observations and assumptions. Requires linear reduced form to be meaningful.

# Arguments
- `m::MarketType`: Market type with equilibrium pairs
- `zsupp::Vector{<:Real}`: Support of instrumental variable
- `asm::Vector{Symbol}`: Vector of assumption symbols
- `kwargs...`: Additional arguments (prange, qrange, imorder)

# Returns
- `Tuple{Float64, Float64}`: Lower and upper bounds on supply slope
"""
function SlopeOfSupply(
  m::MarketType,
  zsupp::Vector{<:Real},
  asm::Vector{Symbol} = Symbol[];
  oss::Bool = false,
  kwargs...,
)
  imorder = _extract_imorder(asm; kwargs...)
  prange, qrange = _extract_ranges(asm; kwargs...)

  jm, gp = _constrained_supply_problem(
    m;
    zsupp = zsupp,
    prange = prange,
    qrange = qrange,
    im = (:IM in asm),
    imorder = imorder,
    oss = oss,
  )
  @objective(jm, Min, gp.bp)
  v = minmax_safe(jm)

  return (v.min, v.max)
end
export SlopeOfSupply

"""
    compute_tp(tp::Function, dp::DiscreteModelParameter) -> Tuple{Float64, Float64}

Compute expected bounds on a target parameter across all market types.

Applies the target parameter function to each market type in the discrete basis
and computes the probability-weighted expected bounds.

# Arguments
- `tp::Function`: Target parameter function that returns (lower_bound, upper_bound)
- `dp::DiscreteModelParameter`: Discrete model parameter with probabilities

# Returns
- `Tuple{Float64, Float64}`: Expected lower and upper bounds
"""
function compute_tp(tp::Function, dp::DiscreteModelParameter)
  df = DataFrame([tp(m) for m in dp.dm.db.m])
  df[!, :pr] = dp.pr
  return (dot(df[!, 1], df[!, 3]), dot(df[!, 2], df[!, 3]))
end

function compute_tp(tp::Function, sp::SmoothModelParameter; quad::Bool = false)
  tbds = [tp(k) for k in (quad ? build_densvec(sp.sb.d, sp.sb.s) : sp.sb.bdraw)]
  val = dot(tbds, sp.pr)
  return (val, val)
end
export compute_tp

function check_dwl_singularity(
  dm::DiscreteModel,
  taxgrid::AbstractVector{<:Real};
  oss::Bool = false,
  kwargs...,
)
  bad_taxes = Set{Float64}()
  for m in dm.db.m
    sd = -SlopeOfDemandEqPrices(m)[1]
    sd > 1 || continue
    _, ssub = SlopeOfSupply(m, dm.db.zsupp, dm.asm; oss = oss, kwargs...)
    rstar = (ssub == Inf) ? 1 / (sd - 1) : (sd + ssub) / ((sd - 1) * ssub)
    for r in taxgrid
      r > rstar && push!(bad_taxes, r)
    end
  end
  if !isempty(bad_taxes)
    msg =
      "For asm = $(dm.asm), some market types have Laffer curve" *
      " peak r* below an evaluated tax rate, so the DWL bounds need not be" *
      " monotone in the tax rate"
    @warn msg affected_tax_rates = sort(collect(bad_taxes))
  end
end
export check_dwl_singularity

function _extract_imorder(asm::Vector{Symbol}; kwargs...)
  if :IM in asm
    @assert haskey(kwargs, :imorder)
    imorder = kwargs[:imorder]
  else
    imorder = nothing
  end
  return imorder
end

function _extract_ranges(asm::Vector{Symbol}; kwargs...)
  if :BS in asm
    @assert haskey(kwargs, :prange)
    prange = kwargs[:prange]
    @assert haskey(kwargs, :qrange)
    qrange = kwargs[:qrange]
  else
    prange = (-Inf, Inf)
    qrange = (-Inf, Inf)
  end
  return prange, qrange
end


#### SMOOTH MODEL TARGET PARAMETERS
# Each target has a method for Sobol draws (a matrix) and one for quadrature
# (a tuple of marginals).

function AvgSlopeOfDemand(bdraw_mat::Matrix{<:Real})
  mean(bdraw_mat[2, :])
end

function AvgSlopeOfDemand(dists::Tuple{Vararg{MarginalOrShifter}})
  moment_mspline_cached(dists[2], 1)
end

function AvgSlopeOfSupply(bdraw_mat::Matrix{<:Real})
  mean(bdraw_mat[4, :])
end

function AvgSlopeOfSupply(dists::Tuple{Vararg{MarginalOrShifter}})
  moment_mspline_cached(dists[4], 1)
end

function MarginalDeadweightLoss(bdraw_mat::Matrix{<:Real}, r::Real)
  bd = @view bdraw_mat[2, :]
  bs = @view bdraw_mat[4, :]
  return mean(_mdwl(bd[i], bs[i], r) for i in eachindex(bd))
end

function MarginalDeadweightLoss(
  dists::Tuple{Vararg{MarginalOrShifter}},
  r::Real,
)
  B1d = dists[2]::CubicMSpline
  B1s = dists[4]::CubicMSpline
  return moment_mspline_welfare_2d(B1d, B1s, (bd, bs) -> _mdwl(bd, bs, r))
end

function MarginalIncidence(bdraw_mat::Matrix{<:Real}, r::Real)
  bd = @view bdraw_mat[2, :]
  bs = @view bdraw_mat[4, :]
  return mean(_micd(bd[i], bs[i], r) for i in eachindex(bd))
end

function MarginalIncidence(dists::Tuple{Vararg{MarginalOrShifter}}, r::Real)
  B1d = dists[2]::CubicMSpline
  B1s = dists[4]::CubicMSpline
  return moment_mspline_welfare_2d(B1d, B1s, (bd, bs) -> _micd(bd, bs, r))
end

function DiscreteDeadweightLoss(bdraw_mat::Matrix{<:Real}, r0::Real, r1::Real)
  @assert r0 != r1 "Tax rates must differ"
  bd = @view bdraw_mat[2, :]
  bs = @view bdraw_mat[4, :]
  return mean(_ddwl(bd[i], bs[i], r0, r1) for i in eachindex(bd))
end

function DiscreteDeadweightLoss(
  dists::Tuple{Vararg{MarginalOrShifter}},
  r0::Real,
  r1::Real,
)
  @assert r0 != r1 "Tax rates must differ"
  B1d = dists[2]::CubicMSpline
  B1s = dists[4]::CubicMSpline
  return moment_mspline_welfare_2d(B1d, B1s, (bd, bs) -> _ddwl(bd, bs, r0, r1))
end

function DiscreteIncidence(bdraw_mat::Matrix{<:Real}, r0::Real, r1::Real)
  @assert r0 != r1 "Tax rates must differ"
  bd = @view bdraw_mat[2, :]
  bs = @view bdraw_mat[4, :]
  return mean(_dicd(bd[i], bs[i], r0, r1) for i in eachindex(bd))
end

function DiscreteIncidence(
  dists::Tuple{Vararg{MarginalOrShifter}},
  r0::Real,
  r1::Real,
)
  @assert r0 != r1 "Tax rates must differ"
  B1d = dists[2]::CubicMSpline
  B1s = dists[4]::CubicMSpline
  return moment_mspline_welfare_2d(B1d, B1s, (bd, bs) -> _dicd(bd, bs, r0, r1))
end

function _discrete_welfare_surplus(bd::Real, bs::Real, r0::Real, r1::Real)
  τ0 = log(1 + r0)
  dτ = log(1 + r1) - τ0

  bsum = bd + bs
  a1 = bs * (1 - bd) / bsum
  a2 = -bd * (1 + bs) / bsum

  a1dτ = a1 * dτ
  a2dτ = a2 * dτ
  exp_a1τ0 = exp(a1 * τ0)
  exp_a2τ0 = exp(a2 * τ0)

  Δcs = -bs / bsum * exp_a1τ0 * dτ * _expm1_over_x(a1dτ)
  Δps = 1 / (1 + bs) * exp_a2τ0 * expm1(a2dτ)
  Δrev = -(1 - bd) * Δcs - (1 + bs) * Δps

  return Δcs, Δps, Δrev
end

function _ddwl(bd::Real, bs::Real, r0::Real, r1::Real)
  Δcs, Δps, Δrev = _discrete_welfare_surplus(bd, bs, r0, r1)
  return (-bd * Δcs + bs * Δps) / Δrev
end

function _dicd(bd::Real, bs::Real, r0::Real, r1::Real)
  Δcs, Δps, _ = _discrete_welfare_surplus(bd, bs, r0, r1)
  return Δcs / (Δcs + Δps)
end

_expm1_over_x(x::Real) = x == 0.0 ? 1.0 : expm1(x) / x

function _mdwl(bd::Real, bs::Real, r::Real)
  if bs != Inf
    denom = bd + bs + r * (1 - bd) * bs
    denom == 0 && throw(DomainError((bd, bs, r), "Zero denominator in _mdwl."))
    (r * bd * bs) / denom
  else
    r * bd / (1 + r * (1 - bd))
  end
end

function _micd(bd::Real, bs::Real, r::Real)
  denom = bd + (1 + r) * bs
  denom == 0 && throw(DomainError((bd, bs, r), "Zero denominator in _micd."))
  ((1 + r) * bs) / denom
end

function moment_mspline_welfare_2d(
  B1d::CubicMSpline,
  B1s::CubicMSpline,
  f::Function,
)
  a1d, b1d = Distributions.minimum(B1d), Distributions.maximum(B1d)
  a1s, b1s = Distributions.minimum(B1s), Distributions.maximum(B1s)

  inner_integral(bd) = begin
    integrand_bs(bs) = begin
      val = f(bd, bs)
      isfinite(val) || throw(
        DomainError((bd, bs), "Non-finite integrand value in 2D quadrature."),
      )
      val * pdf(B1s, bs)
    end
    val, _ = QuadGK.quadgk(integrand_bs, a1s, b1s)
    return val * pdf(B1d, bd)
  end

  I, _ = QuadGK.quadgk(inner_integral, a1d, b1d)
  return I
end

function Wald(bdraw_mat::Matrix{<:Real}, z_indices::Vector{Tuple{Int,Symbol}})
  (mean(WaldNum(bdraw_mat, z_indices)), mean(WaldDenom(bdraw_mat, z_indices)))
end

function WaldNum(
  bdraw_mat::Matrix{<:Real},
  z_indices::Vector{Tuple{Int,Symbol}};
  power::Int = 1,
)
  @assert power ≥ 0 "power must be nonnegative"
  length(z_indices) != 1 && error("WaldNum supports exactly one instrument")
  z_row, side = z_indices[1]
  B1d, B1s, Bz = bdraw_mat[2, :], bdraw_mat[4, :], bdraw_mat[z_row, :]
  num_price_slope = side == :s ? B1d : B1s
  (num_price_slope .* Bz ./ (B1d .+ B1s)) .^ power
end

function WaldDenom(
  bdraw_mat::Matrix{<:Real},
  z_indices::Vector{Tuple{Int,Symbol}};
  power::Int = 1,
)
  @assert power ≥ 0 "power must be nonnegative"
  length(z_indices) != 1 && error("WaldDenom supports exactly one instrument")
  z_row, side = z_indices[1]
  B1d, B1s, Bz = bdraw_mat[2, :], bdraw_mat[4, :], bdraw_mat[z_row, :]
  sgn = side == :s ? -1 : 1
  (sgn .* Bz ./ (B1d .+ B1s)) .^ power
end
