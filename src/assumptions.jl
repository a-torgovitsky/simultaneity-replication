"""
    Exclusion(m::MarketType) -> Bool

Check if the exclusion restriction holds for a market type.

The exclusion restriction requires that if two instrument values produce the same
equilibrium price, they must also produce the same equilibrium quantity. 
Violation would imply division by zero in demand slope calculations.

# Arguments
- `m::MarketType`: Market type containing equilibrium pairs for different instrument values

# Returns
- `Bool`: `true` if exclusion holds, `false` otherwise
"""
function Exclusion(m::MarketType)
  dz = length(m)
  exc = true

  for i = 1:(dz-1), j = (i+1):dz
    Δq = m[i].q - m[j].q
    Δp = m[i].p - m[j].p
    if Δp == 0 && Δq != 0
      exc = false
      break
    end
  end
  return exc
end
export Exclusion

"""
    DownwardSlopingDemand(m::MarketType) -> Bool

Check if the downward sloping demand assumption holds.

This assumption requires that demand slopes downward: when price increases,
quantity decreases, and vice versa. Formally, (Δq × Δp) ≤ 0 for all pairs
of equilibrium points.

# Arguments
- `m::MarketType`: Market type containing equilibrium price-quantity pairs

# Returns
- `Bool`: `true` if demand is downward sloping, `false` otherwise
"""
function DownwardSlopingDemand(m::MarketType)
  dz = length(m)
  dsd = true

  for i = 1:(dz-1), j = (i+1):dz
    Δq = m[i].q - m[j].q
    Δp = m[i].p - m[j].p
    if (Δq * Δp > 0)
      dsd = false
      break
    end
  end
  return dsd
end
export DownwardSlopingDemand

# If so, then im = true, otherwise im = false
"""
    InstrumentMonotonicity(m::MarketType, imorder::Vector{<:Integer}) -> Bool

Check if the instrumental variable satisfies monotonicity with respect to equilibrium prices.

Monotonicity requires that equilibrium prices are weakly increasing in the
instrumental variable when ordered according to `imorder`.

# Arguments
- `m::MarketType`: Market type containing equilibrium pairs
- `imorder::Vector{<:Integer}`: Ordering of instrument values by expected price

# Returns
- `Bool`: `true` if monotonicity holds, `false` otherwise
"""
function InstrumentMonotonicity(m::MarketType, imorder::Vector{<:Integer})
  pvals = [y.p for y in m]
  return issorted(pvals[imorder])
end
export InstrumentMonotonicity

"""
    get_imorder(copr::ConditionalProbability, zsupp::Vector{Int}) -> Vector{Int}

Determine the ordering of instrumental variable values based on expected equilibrium prices.

Computes E[p|z] for each instrument value and returns the ordering that makes
expected prices weakly increasing. This ordering is used for monotonicity checks.

# Arguments
- `copr::ConditionalProbability`: Conditional probability object with price data
- `zsupp::Vector{Int}`: Support values of the instrumental variable

# Returns
- `Vector{Int}`: Indices ordering instrument values by expected price
"""
function get_imorder(copr::ConditionalProbability, zsupp::Vector{Int})
  z = Z(copr.supp)
  @assert ncol(z) == 1
  zname = names(z)[1]
  df = hcat(DataFrame(p = p(copr.supp), pr = copr.pr), z)
  df.prod = df.p .* df.pr
  epgz = combine(groupby(df, zname), :prod => sum => :ep)
  sort!(epgz, [:ep]) # ascending by default
  zorder = epgz[!, zname]
  zmap = Dict(z => i for (i, z) in enumerate(zsupp))
  imorder = [zmap[z] for z in zorder]
  return imorder
end
export get_imorder

"""
    LinearDemand(m::MarketType) -> Bool

Check if demand has a constant (linear) slope across all instrument values.

For linear demand, the slope Δq/Δp must be the same for all pairs of 
equilibrium points in the market type.

# Arguments
- `m::MarketType`: Market type to test for linearity

# Returns
- `Bool`: `true` if demand is linear, `false` otherwise
"""
function LinearDemand(m::MarketType)
  constant_slope = get_constant_slope(m)
  if isnan(constant_slope)
    return false
  else
    return true
  end
end
export LinearDemand

"""
    get_constant_slope(m::MarketType) -> Float64

Compute the constant demand slope if it exists, otherwise return NaN.

Checks if the demand slope Δq/Δp is the same for all pairs of equilibrium
points. Returns the common slope if constant, NaN otherwise.

# Arguments
- `m::MarketType`: Market type to analyze

# Returns
- `Float64`: Constant slope if linear demand, NaN otherwise
"""
function get_constant_slope(m::MarketType)
  dz = length(m)
  constant_slope = NaN

  for i = 1:(dz-1), j = (i+1):dz
    Δq = m[i].q - m[j].q
    Δp = m[i].p - m[j].p

    if Δp == 0
      constant_slope = NaN
      break
    end
    slope = Δq / Δp
    if isnan(constant_slope)
      constant_slope = slope
    elseif !isapprox(slope, constant_slope; rtol = 1e-8, atol = 1e-10)
      return NaN
    end
  end
  return constant_slope
end

"""
    LinearReducedForm(m::MarketType, zsupp::Vector{<:Real}; rtol=1e-8, atol=1e-10) -> Bool

Check if both price and quantity reduced forms are linear in the instrumental variable.

Tests whether p(z) and q(z) are both linear functions of z within the specified
tolerance levels.

# Arguments
- `m::MarketType`: Market type containing equilibrium pairs
- `zsupp::Vector{<:Real}`: Values of the instrumental variable
- `rtol=1e-8`: Relative tolerance for linearity check
- `atol=1e-10`: Absolute tolerance for linearity check

# Returns
- `Bool`: `true` if both reduced forms are linear, `false` otherwise
"""
function LinearReducedForm(
  m::MarketType,
  zsupp::Vector{<:Real};
  rtol = 1e-8,
  atol = 1e-10,
)
  dz = length(m)

  islinear(f) = begin
    x1 = getproperty(m[1], f)
    x2 = getproperty(m[2], f)
    # Get slope and intercept from the first two instrument values
    slope = (x2 - x1) / (zsupp[2] - zsupp[1])
    intercept = x1 - slope * zsupp[1]
    # Check that the linear relationship holds for all other instrument values
    all(
      isapprox(
        getproperty(m[k], f),
        intercept + slope * zsupp[k];
        rtol = rtol,
        atol = atol,
      ) for k = 3:dz
    )
  end

  return islinear(:q) && islinear(:p)
end
export LinearReducedForm

"""
    BoundedDemand(m::MarketType; prange=(-Inf, Inf), qrange=(-Inf, Inf)) -> Bool

Check if demand stays within specified bounds over the price range.

For linear demand, verifies that the demand curve stays within `qrange`
when evaluated at the endpoints of `prange`.

# Arguments
- `m::MarketType`: Market type to check; returns `true` if demand is not linear
- `prange`: Price range to evaluate demand over
- `qrange`: Required quantity bounds

# Returns
- `Bool`: `true` if demand is always feasible, `false` otherwise
"""
function BoundedDemand(
  m::MarketType;
  prange::Tuple{<:Real,<:Real} = (-Inf, Inf),
  qrange::Tuple{<:Real,<:Real} = (-Inf, Inf),
)
  if !LinearDemand(m)
    return true
  end

  _check_range(prange, "prange")
  _check_range(qrange, "qrange")

  slope = get_constant_slope(m)
  intercept = m[1].q - slope * m[1].p
  drange = intercept .+ slope .* prange
  return all(qrange[1] <= d <= qrange[2] for d in drange)
end
export BoundedDemand

"""
    BoundedSupply(m::MarketType, zsupp; oss=false, prange=(-Inf, Inf), qrange=(-Inf, Inf), im=true, imorder=nothing) -> Bool

Check if there exists a supply curve that passes through equilibrium points and stays within bounds.

Solves an optimization problem to determine if an upward-sloping linear supply curve
can pass through all equilibrium points while respecting the specified bounds.

# Arguments
- `m::MarketType`: Market type containing equilibrium pairs
- `zsupp::Vector{<:Real}`: Values of the instrumental variable
- `prange`: Price range for bound checking
- `qrange`: Quantity range for bound checking
- `im=true`: Whether to impose instrument monotonicity constraint
- `imorder`: Ordering for monotonicity (required if `im=true`)

# Returns
- `Bool`: `true` if feasible bounded supply exists, `false` otherwise
"""
function BoundedSupply(
  m::MarketType,
  zsupp::Vector{<:Real};
  oss::Bool = false,
  prange::Tuple{<:Real,<:Real} = (-Inf, Inf),
  qrange::Tuple{<:Real,<:Real} = (-Inf, Inf),
  im::Bool = true,
  imorder::Union{Nothing,Vector{<:Integer}} = nothing,
)
  _check_range(prange, "prange")
  _check_range(qrange, "qrange")

  if im && imorder === nothing
    throw(ArgumentError("If `im=true`, you must pass a vector `imorder`."))
  end

  if all(isinf.(qrange))
    return true
  end

  jm, _ = _constrained_supply_problem(
    m;
    zsupp = zsupp,
    prange = prange,
    qrange = qrange,
    im = im,
    imorder = imorder,
    oss = oss,
  )
  bs = isfeasible(jm)
  return bs
end
export BoundedSupply

"""
    _constrained_supply_problem(m; zsupp, prange, qrange, im, imorder)

Set up the optimization problem for checking bounded supply feasibility.

Creates a JuMP model (Gurobi or HiGHS) that attempts to find supply curve parameters
(intercept, price coefficient, instrument coefficient) that satisfy all constraints.

# Arguments
- `m::MarketType`: Market type with equilibrium pairs
- `zsupp::Vector{<:Real}`: Instrumental variable values
- `prange`: Price bounds for supply evaluation
- `qrange`: Quantity bounds for supply
- `im=true`: Impose instrument monotonicity
- `imorder`: Instrument ordering for monotonicity

# Returns
- Tuple of (JuMP model, named tuple of variables)
"""
function _constrained_supply_problem(
  m::MarketType;
  zsupp::Union{Nothing,Vector{<:Real}} = nothing,
  prange::Tuple{<:Real,<:Real} = (-Inf, Inf),
  qrange::Tuple{<:Real,<:Real} = (-Inf, Inf),
  im::Bool = true,
  imorder::Union{Nothing,Vector{<:Integer}} = nothing,
  oss::Bool = false,
  opt_settings::Dict = Dict(oss ? ("output_flag" => false) : ("OutputFlag" => 0)),
)
  if isnothing(zsupp)
    throw(ArgumentError("Must pass zsupp."))
  end
  if im && isnothing(imorder)
    throw(ArgumentError("Need to pass imorder if im is true."))
  end

  jm = start_optimizer(oss, opt_settings)
  @variable(jm, b1)
  @variable(jm, bp >= 0) # upward-sloping supply
  @variable(jm, bz)

  # imorder[1] <= imorder[end] means price rises with z, so z shifts supply
  # down (bz <= 0)
  if im
    if imorder[1] <= imorder[end]
      @constraint(jm, IM, bz <= 0)
    else
      @constraint(jm, IM, bz >= 0)
    end
  end

  dz = length(m)
  @assert dz == length(zsupp)

  for i = 1:dz
    # Supply must go through equilibrium pairs for each value of z
    @constraint(jm, b1 + bz * zsupp[i] + bp * m[i].p == m[i].q)
    # Supply must also be constrained within the qrange
    for j = 1:2
      if isfinite(qrange[1]) && isfinite(prange[j])
        @constraint(jm, b1 + bz * zsupp[i] + bp * prange[j] >= qrange[1])
      end
      if isfinite(qrange[2]) && isfinite(prange[j])
        @constraint(jm, b1 + bz * zsupp[i] + bp * prange[j] <= qrange[2])
      end
    end
  end
  return jm, (b1 = b1, bz = bz, bp = bp)
end
