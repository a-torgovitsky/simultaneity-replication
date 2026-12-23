"""
A DiscreteModel has three components:
  - DiscreteBasis (db)
  - A vector of assumptions which have already been imposed to create db
  - A dictionary of additional parameters for the assumptions
"""

struct DiscreteModel
  db::DiscreteBasis
  asm::Vector{Symbol}
  params::Dict{Symbol,Any}

  function DiscreteModel(
    db::DiscreteBasis,
    asm::Vector{Symbol};
    oss::Bool = false,
    kwargs...,
  )
    ASMS = [
      :EXC, # exclusion
      :DSD, # downward-sloping demand
      :IM, # instrument monotonicity
      :LD, # linear demand
      :LRF, # linear reduced forms
      :BD, # bounded demand
      :BS, # bounded supply
    ]
    @assert all([a in ASMS for a in asm])

    mt = db.m
    if :EXC in asm
      idx = [Exclusion(m) for m in mt]
      mt = mt[idx]
    end

    if :DSD in asm
      idx = [DownwardSlopingDemand(m) for m in mt]
      mt = mt[idx]
    end

    if :IM in asm
      @assert haskey(kwargs, :imorder)
      idx = [InstrumentMonotonicity(m, kwargs[:imorder]) for m in mt]
      mt = mt[idx]
    end

    if :LD in asm
      idx = [LinearDemand(m) for m in mt]
      mt = mt[idx]
    end

    if :LRF in asm
      idx = [LinearReducedForm(m, db.zsupp) for m in mt]
      mt = mt[idx]
    end

    if :BD in asm
      d = Dict(k => v for (k, v) in kwargs if k in [:qrange, :prange])
      idx = [BoundedDemand(m; d...) for m in mt]
      mt = mt[idx]
    end

    if :BS in asm
      d = Dict(k => v for (k, v) in kwargs if k in [:qrange, :prange, :imorder])
      d[:im] = (:IM in asm)
      idx = [BoundedSupply(m, db.zsupp; oss = oss, d...) for m in mt]
      mt = mt[idx]
    end

    if length(mt) == 0
      throw(ArgumentError("Assumptions have eliminated all markets!"))
    end

    db = DiscreteBasis(mt, db.zsupp)
    return new(db, asm, Dict(kwargs))
  end
end

"""
    DiscreteModel(db::DiscreteBasis, asm::Vector{Symbol}; kwargs...)

Create a discrete model by applying assumptions to filter market types.

# Arguments
- `db::DiscreteBasis`: Discrete basis of market types
- `asm::Vector{Symbol}`: Assumptions to apply (e.g., [:EXC, :DSD, :IM])
- `kwargs...`: Additional parameters (imorder, qrange, prange)

# Returns
- `DiscreteModel`: Model with filtered market types satisfying assumptions
"""
DiscreteModel
export DiscreteModel

"""
A DiscreteModelParameter is DiscreteModel with a specific probability vector that
applies to each component in its basis.
"""
struct DiscreteModelParameter{T<:Real}
  dm::DiscreteModel
  pr::Vector{T}
end
export DiscreteModelParameter

"""
    fitmodel(copr::ConditionalProbability, asm::Vector{Symbol}; kwargs...) -> DiscreteModelParameter

Fit a discrete model to data by finding optimal probability weights.

Solves a least-squares problem to find probability weights on market types
that best match the observed conditional probabilities.

# Arguments
- `copr::ConditionalProbability`: Observed conditional probabilities
- `asm::Vector{Symbol}`: Assumptions to apply when creating the model
- `kwargs...`: Additional parameters for model creation

# Returns
- `DiscreteModelParameter`: Fitted model with optimal probability weights
"""
function fitmodel(
  copr::ConditionalProbability,
  asm::Vector{Symbol};
  oss::Bool = false,
  opt_settings::Dict = Dict(
    oss ? ("output_flag" => false) : ("OutputFlag" => 0),
  ),
  kwargs...,
)
  db = DiscreteBasis(copr)
  dm = DiscreteModel(db, asm; oss = oss, kwargs...)

  jm = start_optimizer(oss, opt_settings)
  pi = _define_mass_points!(jm, dm.db)
  obseqmat = _compute_obseq_mat(copr, dm.db)
  resid = obseqmat * pi - copr.pr
  @objective(jm, Min, dot(resid, resid))
  mincrit, st = optsafe(jm)
  pimin = !isnan(mincrit) ? value.(pi) : fill(NaN, length(pi))

  return DiscreteModelParameter(dm, pimin)
end
export fitmodel

"""
    ConditionalProbability(dp::DiscreteModelParameter) -> ConditionalProbability

Convert a discrete model parameter back to conditional probability form.

Aggregates market types with their probability weights to create
a conditional probability object compatible with the original data format.

# Arguments
- `dp::DiscreteModelParameter`: Discrete model with probability weights

# Returns
- `ConditionalProbability`: Conditional probabilities implied by the model
"""
function ConditionalProbability(dp::DiscreteModelParameter)
  rows = NamedTuple[]

  # iterate over support points
  for (i, m) in enumerate(dp.dm.db.m)
    for (zidx, y) in enumerate(m)
      push!(rows, (q = y.q, p = y.p, z = dp.dm.db.zsupp[zidx], pr = dp.pr[i]))
    end
  end

  df = DataFrame(rows)

  # group by unique (q,p,z) and sum the probabilities
  df = combine(groupby(df, [:q, :p, :z]), :pr => sum => :pr)
  supp = Data(select(df, [:q, :p, :z]))
  pr = select(df, [:pr])[:, 1]
  return ConditionalProbability(supp, pr)
end


# ──────────────────────────────────────────────────────────────────────
# SmoothModel
# ──────────────────────────────────────────────────────────────────────

"""
A SmoothModelParameter is SmoothBasis with a specific probability vector that
applies to each component in its basis.
"""
struct SmoothModelParameter{T<:Real}
  sb::SmoothBasis
  pr::Vector{T}
end
export SmoothModelParameter


"""
    fitmodel(match_obj::Union{ConditionalCDF,ReducedFormCoeff}, sb::SmoothBasis; kwargs...)

Find the weights on the basis functions of `sb` that minimize the squared
distance to `match_obj`: the conditional CDF (full information) or the reduced
form coefficients (limited information).

# Arguments
- `match_obj`: Observed conditional cdf values or reduced form coefficients.
- `sb::SmoothBasis`: Smooth basis specification.

# Returns
- `SmoothModelParameter`: Fitted model with optimal probability weights, or
  `(sp, criterion, status)` if `diagnostic = true`.
"""
function fitmodel(
  match_obj::Union{ConditionalCDF,ReducedFormCoeff},
  sb::SmoothBasis;
  oss::Bool = false,
  diagnostic::Bool = false,
  rect::Bool = false,
  rect_buffer::NamedTuple{(:p, :q),<:Tuple{Real,Real}} = (p = 0.0, q = 0.0), # additive buffer for p and q
  rect_tol::Real = 1e-3,
  wald::Bool = false,
  wald_tol::Real = 0.2,
  wald_data::Union{Nothing,Data} = nothing,
  bar::Bool = false,
  method::Symbol = oss ? :aux : :rsoc,
  drop::Union{Nothing,Tuple{Int,Int},AbstractVector{<:Tuple{Int,Int}}} = nothing,
  quad::Bool = false,
  pweight::Union{Nothing,ReducedFormCov} = nothing,
  opt_settings::Dict = Dict(
    oss ? ("output_flag" => false) : ("OutputFlag" => 0),
  ),
  pen::Bool = false,
  pen_lambda::Real = 0.1,
)
  oss &&
    method === :rsoc &&
    error("HiGHS does not support SOC; choose method=:aux.")

  full = match_obj isa ConditionalCDF
  jm = start_optimizer(oss, opt_settings)
  pi = _define_mass_points!(jm, sb)
  # optionally use homogeneous barrier algorithm to avoid numerical error
  bar && set_optimizer_attribute(jm, "BarHomogeneous", 1)

  @info "fitmodel: computing obseqmat"
  if full
    obseqmat = _compute_obseq_mat(match_obj.supp, sb)
    b = match_obj.pr
  else
    obseqmat = _compute_obseq_mat(sb, match_obj.l; quad = quad, drop = drop)
    b = match_obj.coeffs
  end

  if rect && full
    @info "Adding rectangle constraints"
    df = match_obj.supp.df
    pnm = match_obj.supp.p
    qnm = match_obj.supp.q
    znm = only(setdiff(names(df), [pnm, qnm]))
    pmin, pmax = extrema(df[!, pnm])
    qmin, qmax = extrema(df[!, qnm])

    corner(zv, pv, qv) = Data(DataFrame(pnm => [pv], qnm => [qv], znm => [zv]))
    A(zv, pv, qv) = _compute_obseq_mat(corner(zv, pv, qv), sb)

    pmin = pmin - rect_buffer.p
    pmax = pmax + rect_buffer.p
    qmin = qmin - rect_buffer.q
    qmax = qmax + rect_buffer.q
    @info "Bounding rectangle" quantity = (qmin, qmax) price = (pmin, pmax)
    A_ne0 = A(0, pmax, qmax)
    A_ne1 = A(1, pmax, qmax)

    A_se0, A_nw0 = A(0, pmin, qmax), A(0, pmax, qmin)
    A_se1, A_nw1 = A(1, pmin, qmax), A(1, pmax, qmin)

    @constraint(jm, A_se0 * pi .<= rect_tol)
    @constraint(jm, A_nw0 * pi .<= rect_tol)
    @constraint(jm, 1 .- A_ne0 * pi .<= rect_tol)
    @constraint(jm, A_se1 * pi .<= rect_tol)
    @constraint(jm, A_nw1 * pi .<= rect_tol)
    @constraint(jm, 1 .- A_ne1 * pi .<= rect_tol)
  end

  if wald && full
    @info "Adding Wald estimate constraints"
    isnothing(wald_data) &&
      error("wald = true requires wald_data to be specified.")
    _add_wald_constraints!(jm, pi, sb; tol = wald_tol, data = wald_data)
  end

  resid = obseqmat * pi - b

  if pweight isa ReducedFormCov
    @info "applying precision weighting"
    V = pweight.covmat
    @assert size(V, 1) == size(V, 2) "pweight.covmat must be square."
    @assert size(V, 1) == length(resid) "covmat dim $(size(V)) does not match resid length $(length(resid))."

    vars = diag(V)
    @assert all(>(0), vars) "Diagonal of covmat must be strictly positive to form SE weights."

    resid ./= sqrt.(vars)
  end

  t = _add_quadratic_obj(resid, full, method, jm)
  if pen
    @info "Adding L2 penalty" pen_lambda
    @objective(jm, Min, t + pen_lambda * sum(pi[i]^2 for i in eachindex(pi)))
  else
    @objective(jm, Min, t)
  end

  mincrit, st = optsafe(jm)
  pimin = !isnan(mincrit) ? value.(pi) : fill(NaN, length(pi))

  return diagnostic ? (SmoothModelParameter(sb, pimin), mincrit, st) :
         SmoothModelParameter(sb, pimin)
end

# helper for wald constraints:
function _add_wald_constraints!(
  jm::Model,
  pi,
  sb::SmoothBasis;
  tol::Real = 0.2,
  data::Data,
)
  z_indices = _find_z_indices(sb)
  x = [Wald(k, z_indices) for k in sb.bdraw]
  num = sum(pi[k] * first.(x)[k] for k in eachindex(pi))
  denom = sum(pi[k] * last.(x)[k] for k in eachindex(pi))
  data_wald = Wald(data)

  # assert monotonicity: all basis functions must have same sign
  denom_signs = sign.(last.(x))
  @assert allequal(denom_signs) (
    "_add_wald_constraints!: the Wald denominator must have the same sign " *
    "under every basis function (instrument monotonicity)"
  )
  s = first(denom_signs)

  @constraint(jm, (data_wald - s * tol) * denom <= num)
  @constraint(jm, num <= (data_wald + s * tol) * denom)
  @constraint(jm, s * denom >= 1e-10)
end

"""
    ConditionalCDF(sp::SmoothModelParameter,
                   data::Data;
                   grid::Bool = false,
                   nquantiles::Union{Nothing,Int} = nothing,
                   append_orig::Bool = false) -> ConditionalCDF

Convert smooth model parameter to cdf over a **specified** set of support points.

# Arguments
- `sp::SmoothModelParameter`: Smooth model with probability weights.
- `data::Data`: Support points for cdf output.
- `grid::Bool`: if `true`, evaluate the cdf on a grid of (P, Q) for each Z = z
  instead of at the rows of `data`.
- `nquantiles`: if given, the grid uses `nquantiles` roughly equally spaced
  order statistics of P and of Q; otherwise all observed values.
- `append_orig::Bool`: whether to add the rows of `data` to the grid.

# Returns
- `ConditionalCDF`: cdf values across specified support.

# Notes
- Supports one instrument and no covariates.
"""
function ConditionalCDF(
  sp::SmoothModelParameter,
  data::Data;
  grid::Bool = false,
  nquantiles::Union{Nothing,Int} = nothing,
  append_orig::Bool = false,
)

  if !grid && !isnothing(nquantiles)
    throw(ArgumentError("nquantiles may only be specified when grid = true"))
  end
  if grid && !isnothing(nquantiles) && nquantiles <= 0
    throw(ArgumentError("nquantiles must be a positive integer"))
  end

  if append_orig && (!grid || isnothing(nquantiles))
    throw(
      ArgumentError(
        "append_orig = true is only allowed when grid = true and nquantiles is specified",
      ),
    )
  end


  # base CDF on provided support
  base_pr = _compute_obseq_mat(data, sp.sb) * sp.pr

  @assert length(zcols(data)) == 1 "SP -> CDF expects exactly one instrument."
  @assert ncol(X(data)) == 0 "SP -> CDF expects no covariates."

  if !grid
    return ConditionalCDF(
      Data(data.df; p = data.p, q = data.q, zsel = data.zsel, xsel = data.xsel);
      pr = base_pr,
    )
  else
    return _grid_conditional_cdf(
      sp,
      data,
      data.df;
      nquantiles = nquantiles,
      append_orig = append_orig,
    )
  end

end

# Helpers for SP -> CDF

# Build within-Z Cartesian grid of observed p's and q's
function _grid_by_z(
  df::DataFrame,
  pcol::Symbol,
  qcol::Symbol,
  zcol::Symbol,
  nquantiles::Union{Nothing,Int} = nothing,
)
  frames = DataFrame[]
  for sdf in groupby(df, zcol)
    puniq = sort(unique(sdf[!, pcol]))
    quniq = sort(unique(sdf[!, qcol]))
    zval = first(sdf[!, zcol])

    if isnothing(nquantiles)
      pu = puniq
      qu = quniq
    else
      nup = length(puniq)
      nuq = length(quniq)
      if nquantiles > min(nup, nuq)
        throw(
          ArgumentError(
            "nquantiles = $nquantiles exceeds number of unique p ($nup) or q ($nuq) for Z = $zval",
          ),
        )
      end

      if nquantiles < 2
        throw(
          ArgumentError(
            "nquantiles must be at least 2 for Z = $zval (got $nquantiles)",
          ),
        )
      end

      ip = round.(Int, range(1, nup; length = nquantiles))
      iq = round.(Int, range(1, nuq; length = nquantiles))
      pu = puniq[ip]
      qu = quniq[iq]
    end

    @info "Grid dimension" zval = zval n_prices = length(pu) n_quantities =
      length(qu) n_total = (length(pu) * length(qu))

    dfp = DataFrame()
    dfp[!, pcol] = pu

    dfq = DataFrame()
    dfq[!, qcol] = qu

    cross = crossjoin(dfp, dfq)
    cross[!, zcol] .= first(sdf[!, zcol])
    push!(frames, cross)
  end
  @info "Total grid dimensions" sum(nrow, frames)
  return vcat(frames...; cols = :union)
end

function _grid_conditional_cdf(
  sp::SmoothModelParameter,
  data::Data,
  final_df::DataFrame;
  nquantiles::Union{Nothing,Int} = nothing,
  append_orig::Bool = false,
)
  @assert length(zcols(data)) == 1 "grid mode expects exactly one instrument."
  pcol = Symbol(data.p)
  qcol = Symbol(data.q)
  zcol = Symbol(zcols(data)[1])

  # Build the full per-Z grid
  grid_df = _grid_by_z(final_df, pcol, qcol, zcol, nquantiles)

  # append original data if needed
  if append_orig && !isnothing(nquantiles)
    grid_df = unique(vcat(grid_df, final_df; cols = :union), [pcol, qcol, zcol])
  end

  # Evaluate CDF on the grid
  pr_grid = _cdf_for_rows(sp, grid_df; pcol = pcol, qcol = qcol, zcol = zcol)

  return ConditionalCDF(
    Data(grid_df; p = data.p, q = data.q, zsel = data.zsel, xsel = data.xsel);
    pr = pr_grid,
  )
end

# Build small Data for 1 or more rows and return CDF under sp
# Chunked to avoid materializing a huge obseqmat at once. 
function _cdf_for_rows(
  sp::SmoothModelParameter,
  rows::DataFrame;
  pcol::Symbol,
  qcol::Symbol,
  zcol::Symbol,
  batch_size::Int = 1000,
)
  n = nrow(rows)
  out = Vector{Float64}(undef, n)

  @inbounds for i = 1:batch_size:n
    j = min(i + batch_size - 1, n)
    # Build a small Data obj for this batch only
    tmp = Data(rows[i:j, :]; p = String(pcol), q = String(qcol))
    # Compute per-chunk CDFs and store them
    out[i:j] = _compute_obseq_mat(tmp, sp.sb) * sp.pr
  end

  return out
end


# SMOOTH DGP (model + distribution of exogenous variables)
# only used for dataset simulation
"""
    SmoothDGP


# Fields
- `sp::SmoothModelParameter`: a smooth basis with specific probability vector
  for the mixture distribution.
- `zdist::Vector`: Empirical distributions of the columns of `Z`, constructed
  from a dataset.
"""
struct SmoothDGP
  sp::SmoothModelParameter
  zdist::Vector

  function SmoothDGP(sp::SmoothModelParameter, zdist::AbstractVector)
    @assert all(z -> z isa Distributions.UnivariateDistribution, zdist) "zdist must be a vector of UnivariateDistributions."
    return new(sp, zdist)
  end
end
export SmoothDGP

"""
    SmoothDGP(sp::SmoothModelParameter, data::Data)

Outer constructor that builds the empirical `zdist` from the dataset and returns
a `SmoothDGP`. For each `Z` column, it builds a `DiscreteNonParametric`
distribution using empirical proportions in that column.
"""
function SmoothDGP(sp::SmoothModelParameter, data::Data)
  zdf = Z(data)
  zdist = [_empirical_discrete(zdf[!, j]) for j = 1:ncol(zdf)]
  return SmoothDGP(sp, zdist)
end

# Empirical DiscreteNonParametric for one column (skip missings, require numeric/bool)
function _empirical_discrete(col)
  v = collect(skipmissing(col))
  isempty(v) && throw(
    ArgumentError(
      "Column has only missings; cannot form empirical distribution.",
    ),
  )
  @assert eltype(v) <: Real "Non-numeric column; expected numeric to form DiscreteNonParametric."

  pm = StatsBase.proportionmap(v)
  supp = collect(keys(pm))
  probs = [pm[s] for s in supp]
  return Distributions.DiscreteNonParametric(supp, probs)
end

# Input: a DGP, a number of observations
# Output: data (P, Q, Z)
function draw_data(
  sdgp::SmoothDGP;
  n::Int64 = 10^5,
  rng::AbstractRNG = Random.default_rng(),
)
  zdist = sdgp.zdist
  zcols = [
    DataFrame(Symbol(:z, j) => rand(rng, zdist[j], n)) for j = 1:length(zdist)
  ]
  data = hcat(zcols...)

  # draw random coefficients
  b = draw_random_coef(sdgp.sp.sb, sdgp.sp.pr, n; rng = rng)

  nz = length(zdist)
  z = Matrix(data[:, 1:nz])
  data.p, data.q, zd, zs =
    fill(NaN, n), fill(NaN, n), fill(NaN, n), fill(NaN, n)
  for i = 1:n
    zterms = _get_zterms(b[5:end, i], z[i, :]')
    zd[i], zs[i] = zterms.d[1], zterms.s[1]
  end

  data.p = ((b[1, :] .- b[3, :]) .+ zd .- zs) ./ (b[2, :] .+ b[4, :]) # equilibrium price
  data.q = b[1, :] .- b[2, :] .* data.p .+ zd # equilibrium quantity

  output = Data(data)
  return output
end
export draw_data


# Grid of (Q, P, Z) at quantiles of the data
function _grid_data(data::Data, nq::Integer; nz::Union{Nothing,Int} = nothing)
  qq = unique(quantile(q(data), range(0.0, 1.0; length = nq)))
  pp = unique(quantile(p(data), range(0.0, 1.0; length = nq)))

  qp = crossjoin(DataFrame(data.q => qq), DataFrame(data.p => pp)) # nq * nq rows

  # build supports per Z/X column using original colnames
  zxnames = vcat(zcols(data), xcols(data))
  zxdfs = [DataFrame(zx => _support(data.df[!, zx]; nz = nz)) for zx in zxnames]

  # crossjoin everything to get full grid
  df = reduce(crossjoin, (qp, zxdfs...))

  return Data(df; p = data.p, q = data.q, zsel = data.zsel, xsel = data.xsel)
end

# Support for Z/X columns:
# - if nz is nothing or ≥ #unique: return all unique values;
# - else: nz many type-3 quantiles, then take the unique quantiles
function _support(col; nz::Union{Nothing,Int} = nothing)
  v = collect(skipmissing(col))
  u = sort(unique(v))

  if nz === nothing || nz >= length(u)
    return u
  end

  probs = range(0.0, 1.0; length = nz)
  qvals = _quantile_type3(v, probs)
  return sort(unique(qvals))
end

# Type-3 quantiles (Hyndman & Fan Q3):
# Q3(p) = X_(k) where k is the order statistic index nearest to n*p,
# with ties rounded to the even integer.
# Statistics.quantile supports only types 4-9.
function _quantile_type3(
  v::AbstractVector{<:Real},
  probs::AbstractVector{<:Real},
)
  x = sort(v)
  n = length(x)
  @assert n > 0 "Cannot compute quantiles of an empty vector."

  out = Vector{eltype(x)}(undef, length(probs))

  @inbounds for (k, p) in enumerate(probs)
    if p <= 0
      idx = 1
    elseif p >= 1
      idx = n
    else
      r = p * n
      # ties-to-even rounding (so we get nearest even order statistic)
      idx = round(Int, r)
      idx = clamp(idx, 1, n)
    end
    out[k] = x[idx]
  end

  return out
end


# RECOVERING REDUCED FORM COEFFS FROM AN SP
function ReducedFormCoeff(
  sp::SmoothModelParameter,
  l::Int;
  quad::Bool = false,
  drop::Union{Nothing,Tuple{Int,Int},AbstractVector{<:Tuple{Int,Int}}} = nothing,
)
  coeffs = _compute_obseq_mat(sp.sb, l; quad = quad, drop = drop) * sp.pr
  return ReducedFormCoeff(l, coeffs)
end
