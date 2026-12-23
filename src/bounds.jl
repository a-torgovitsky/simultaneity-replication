"""
    bounds(dm::DiscreteModel, copr::ConditionalProbability, tp::Function; obseq_tol=0.0)

Compute bounds on a target parameter using the discrete basis approach.

Solves optimization problems to find the minimum and maximum expected values
of the target parameter over all discrete model parameters consistent with
the observational equivalence constraints.

# Arguments
- `dm::DiscreteModel`: Discrete model with assumptions already imposed
- `copr::ConditionalProbability`: Conditional probability for observational equivalence
- `tp::Function`: Target parameter function that maps MarketType to (lower, upper) bounds
- `obseq_tol=0.0`: Tolerance for observational equivalence constraints (0 imposes equality)

# Returns
- Named tuple with `bounds::Tuple{Float64,Float64}` and `dp_at_bounds` containing the
  discrete model parameters that achieve the bounds
"""
function bounds(
  dm::DiscreteModel,
  copr::ConditionalProbability,
  tp::Function;
  obseq_tol::Real = 0.0,
  oss::Bool = false,
  opt_settings::Dict = Dict(
    oss ? ("output_flag" => false) : ("OutputFlag" => 0),
  ),
)

  jm = start_optimizer(oss, opt_settings)
  pi = _define_mass_points!(jm, dm.db)

  # Add observational equivalence constraints
  obseqmat = _compute_obseq_mat(copr, dm.db)
  # With obseq_tol = 0 these are equality constraints
  @constraint(jm, obseq1, (obseqmat * pi - copr.pr) .<= obseq_tol)
  @constraint(jm, obseq2, (obseqmat * pi - copr.pr) .>= -obseq_tol)

  # Objective function
  # tbds[k] is the (lower, upper) target value for market type k
  tbds = [tp(m) for m in dm.db.m]
  if any(x -> any(isnan, x), tbds)
    error(
      "Target parameter is NaN for some market types, for example a slope " *
      "of demand when equilibrium prices are identical.",
    )
  end
  if any(isinf(t[1]) || isinf(t[2]) for t in tbds)
    error(
      "Market-type target parameter bounds contain infinite entries, which " *
      "JuMP does not accept.",
    )
  end

  # Minimize first, then maximize
  @objective(jm, Min, sum(pi[k] * tbds[k][1] for k in eachindex(pi)))
  lb, stlb = optsafe(jm)
  pilb = !isnan(lb) ? value.(pi) : fill(NaN, length(pi))

  !oss && set_optimizer_attribute(jm, "LPWarmStart", 0)

  @objective(jm, Max, sum(pi[k] * tbds[k][2] for k in eachindex(pi)))
  ub, stub = optsafe(jm)
  piub = !isnan(ub) ? value.(pi) : fill(NaN, length(pi))

  r = Dict(:bounds => (lb, ub), :status => (stlb, stub), :width => ub - lb)
  dplb = DiscreteModelParameter(dm, pilb)
  dpub = DiscreteModelParameter(dm, piub)
  return (bounds = r[:bounds], dp_at_bounds = (lb = dplb, ub = dpub))
end
export bounds

"""
    _define_mass_points!(jm::Model, basis::Union{DiscreteBasis, SmoothBasis}) -> Vector{VariableRef}

Define probability mass point variables for optimization.

Adds variables πᵢ ≥ 0 for each market type (in the discrete basis) or each
basis function (in the smooth basis), along with the constraint that 
they sum to 1.

# Arguments
- `jm::Model`: Gurobi model to add variables to
- `basis::Union{DiscreteBasis, SmoothBasis}`: Discrete or smooth basis.

# Returns
- Vector of probability variables
"""
function _define_mass_points!(
  jm::Model,
  basis::Union{DiscreteBasis,SmoothBasis},
)
  @variable(jm, pi[1:length(basis)] >= 0)
  @constraint(jm, sum(pi) == 1)
  return pi
end

"""
    _compute_obseq_mat(copr::ConditionalProbability, db::DiscreteBasis) -> SparseMatrixCSC

Compute the observational equivalence matrix.

Creates a matrix where entry (i,j) is 1 if data point i is consistent with
market type j in the discrete basis, and 0 otherwise.

# Arguments
- `copr::ConditionalProbability`: Conditional probability with observed data
- `db::DiscreteBasis`: Discrete basis with market types

# Returns
- Sparse matrix mapping data observations to compatible market types
"""
function _compute_obseq_mat(copr::ConditionalProbability, db::DiscreteBasis)
  nrows = nsupp(copr)
  ncols = length(db)
  oeqmat = spzeros(Int, nrows, ncols)

  @assert zdim(copr.supp) == 1
  for i = 1:nrows
    qi = q(copr.supp)[i]
    pi = p(copr.supp)[i]
    zi = Z(copr.supp)[i, 1]

    zidx = findall(==(zi), db.zsupp)
    @assert length(zidx) == 1
    zidx = zidx[1] # convert to scalar

    idx = _find_compat_idxs(typeof(copr), db, zidx, qi, pi, ncols)
    oeqmat[i, idx] .= 1
  end

  return oeqmat
end

function _find_compat_idxs(
  _::Type{<:ConditionalProbability},
  db::DiscreteBasis,
  zidx::Integer,
  qi::Real,
  pi::Real,
  ncols::Integer,
)
  findall(j -> db.m[j][zidx].q == qi .&& db.m[j][zidx].p == pi, 1:ncols)
end

# SMOOTH BASIS METHODS
"""
    bounds(sb::SmoothBasis, match_obj, tp::Function; kwargs...)

Bounds on the target `tp` over weights `π ≥ 0`, `∑ π = 1` on the basis
functions of `sb`.

- `match_obj` is a `ConditionalCDF` (full information), a `ReducedFormCoeff`
  (limited information), or `nothing` (no observational equivalence
  constraints).
- Without `κ` and `c_star`, observational equivalence is imposed exactly. With
  them, the criterion enters the objective with penalty `κ`, and `κ * c_star` is
  subtracted from the lower bound and added to the upper bound.
- `tp` takes a basis function's Sobol draws (a matrix) or, with `quad = true`,
  its marginals.

# Returns
- Named tuple:
  - `bounds::Tuple{Float64,Float64}`: `(lb, ub)`.
  - `sp_at_bounds`: `(lb = SmoothModelParameter, ub = SmoothModelParameter)` with
    the π recovered at each optimum.
"""
function bounds(
  sb::SmoothBasis,
  match_obj::Union{ConditionalCDF,ReducedFormCoeff,Nothing},
  tp::Function;
  obseq_tol::Real = 0.0,
  oss::Bool = false,
  quad::Bool = false,
  mem::Bool = false,
  κ::Tuple{Union{Real,Nothing},Union{Real,Nothing}} = (nothing, nothing),
  c_star::Union{Nothing,Real} = nothing,
  method::Symbol = oss ? :aux : :rsoc,
  bar::Bool = false,
  drop::Union{Nothing,Tuple{Int,Int},AbstractVector{<:Tuple{Int,Int}}} = nothing,
  pweight::Union{Nothing,ReducedFormCov} = nothing,
  opt_settings::Dict = Dict(
    oss ? ("output_flag" => false) : ("OutputFlag" => 0),
  ),
)
  oss &&
    method === :rsoc &&
    error("HiGHS does not support SOC; choose method=:aux.")

  # first infer what we're matching on
  match =
    match_obj isa ConditionalCDF ? :full :
    match_obj isa ReducedFormCoeff ? :rfcoeffs : :none

  # unpack κ and define est boolean
  κ_lb, κ_ub = κ
  # require either both specified or both nothing
  if (κ_lb === nothing) != (κ_ub === nothing)
    error(
      "bounds: either both κ_lb and κ_ub must be provided or both must be `nothing`.",
    )
  end
  est = κ_lb !== nothing

  # ensure we are passing both kappa and c_star args (or neither)
  if est != (c_star !== nothing)
    error(
      "bounds: (κ_lb, κ_ub) non-`nothing` requires non-`nothing` c_star (estimation), " *
      "and vice versa.",
    )
  end

  if est && match == :none
    error(
      "bounds: estimation (non-`nothing` κ) requires a ConditionalCDF or ReducedFormCoeff ",
    )
  end

  jm = start_optimizer(oss, opt_settings)
  pi = _define_mass_points!(jm, sb)
  # for large full info models: use dual simplex only to save memory
  !oss && mem && match == :full && set_optimizer_attribute(jm, "Method", 1)
  # optionally use homogeneous barrier algorithm to avoid numerical error
  !oss && bar && set_optimizer_attribute(jm, "BarHomogeneous", 1)

  @info "bounds: compute obseqmat"
  # observational-equivalence and residuals
  if match == :full
    obseqmat = _compute_obseq_mat(match_obj.supp, sb)
    resid = obseqmat * pi .- match_obj.pr
  elseif match == :rfcoeffs
    obseqmat = _compute_obseq_mat(sb, match_obj.l; quad = quad, drop = drop)
    resid = obseqmat * pi .- match_obj.coeffs

    if pweight isa ReducedFormCov
      @info "applying precision weighting"
      V = pweight.covmat
      @assert size(V, 1) == size(V, 2) "pweight.covmat must be square."
      @assert size(V, 1) == length(resid) "covmat dim $(size(V)) does not match resid length $(length(resid))."

      vars = diag(V)
      @assert all(>(0), vars) "Diagonal of covmat must be strictly positive to form SE weights."

      resid ./= sqrt.(vars)
    end
  elseif match == :none
    # no observational equivalence constraints (logical bounds)
    obseqmat = nothing
    resid = nothing
  else
    error("bounds: `match` must be one of :full, :rfcoeffs, :none")
  end

  # Constraints: only in population version
  if !est && match != :none
    if obseq_tol == 0
      @constraint(jm, obseqeq, resid .== 0)
    else
      @constraint(jm, obseq1, resid .<= obseq_tol)
      @constraint(jm, obseq2, resid .>= -obseq_tol)
    end
  end

  # for large full info problems, throw away obseqmat once we've added constraints
  (mem && match == :full) && (obseqmat = nothing)

  # Objective function
  # tbds[k] is the target value under basis function k
  tbds = [tp(k) for k in (quad ? build_densvec(sb.d, sb.s) : sb.bdraw)]

  if any(isinf(t) for t in tbds)
    error(
      "Target parameter vector has infinite entries, which JuMP does not accept.",
    )
  end

  # Soft constraint penalty terms (0,0 in population version)
  pen_lb, pen_ub =
    _bounds_penalty_terms(est, κ_lb, κ_ub, resid, match, method, jm)

  # Minimize first
  @objective(jm, Min, sum(pi[k] * tbds[k] for k in eachindex(pi)) + pen_lb)
  lb, stlb = optsafe(jm)
  pilb = !isnan(lb) ? value.(pi) : fill(NaN, length(pi))

  # disable warm start so that Gurobi presolves the maximization
  !oss && set_optimizer_attribute(jm, "LPWarmStart", 0)

  # Now maximize
  @objective(jm, Max, sum(pi[k] * tbds[k] for k in eachindex(pi)) + pen_ub)
  ub, stub = optsafe(jm)
  piub = !isnan(ub) ? value.(pi) : fill(NaN, length(pi))

  splb = SmoothModelParameter(sb, pilb)
  spub = SmoothModelParameter(sb, piub)

  # Adjust bounds by κ * c* for estimation
  if est
    lb -= κ_lb * c_star
    ub += κ_ub * c_star
  end

  return (bounds = (lb, ub), sp_at_bounds = (lb = splb, ub = spub))
end

function _add_quadratic_obj(resid, full::Bool, method::Symbol, jm)
  n = length(resid)

  if method === :rsoc
    @variable(jm, t >= 0)
    scale = full ? (0.5 * n) : 0.5
    @constraint(jm, [t, scale, resid...] in JuMP.RotatedSecondOrderCone())
  elseif method === :aux
    @variable(jm, r[1:n])
    @constraint(jm, r .== resid)
    qform = dot(r, r)
    t = full ? (qform / n) : qform
  else
    throw(
      ArgumentError(
        "Invalid method=$(repr(method)). Must be one of :rsoc, :aux.",
      ),
    )
  end

  return t
end

function _bounds_penalty_terms(
  est::Bool,
  κ_lb::Union{Nothing,Real},
  κ_ub::Union{Nothing,Real},
  resid,
  match::Symbol,
  method::Symbol,
  jm,
)
  est || return 0.0, 0.0

  t = _add_quadratic_obj(resid, match === :full, method, jm)
  pen_lb = κ_lb * t
  pen_ub = -κ_ub * t
  return pen_lb, pen_ub
end

function bounds(
  sb::SmoothBasis,
  rfcoeff::ReducedFormCoeff,
  rfcov::ReducedFormCov,
  tp::Function;
  oss::Bool = false,
  opt_settings::Dict = Dict(
    oss ? ("output_flag" => false) : ("OutputFlag" => 0),
  ),
  quad::Bool = false,
  alpha::Real = 0.05,
  drop::Union{Nothing,Tuple{Int,Int},AbstractVector{<:Tuple{Int,Int}}} = nothing,
)
  jm = start_optimizer(oss, opt_settings)
  pi = _define_mass_points!(jm, sb)
  obseqmat = _compute_obseq_mat(sb, rfcoeff.l; quad = quad, drop = drop)
  b = rfcoeff.coeffs
  covmat = rfcov.covmat

  # Wald/SOC inference constraint: (Lπ - ρ̂)' V̂^{-1} (Lπ - ρ̂) ≤ χ²_{M,1-α}
  M = length(b)
  chi_crit = quantile(Chisq(M), 1 - alpha)

  L = try
    cholesky(Symmetric(covmat); check = true).L
  catch err
    error(
      "ReducedFormCov.covmat is not SPD (Cholesky failed), so the Wald/SOC " *
      "constraint is undefined. l = $(rfcoeff.l). Original error: $(err)",
    )
  end

  # If V = L L' (where L is lower triangular), then V^{-1} = L^{-T}L^{-1} and
  # r'V^{-1}r = ||L^{-1} r||² with r = (obseqmat*π - ρ̂).
  Atilde = L \ obseqmat
  btilde = L \ b
  @constraint(jm, [sqrt(chi_crit); Atilde * pi .- btilde] in SecondOrderCone())

  # Objective function
  # tbds[k] is the target value under basis function k
  tbds = [tp(k) for k in (quad ? build_densvec(sb.d, sb.s) : sb.bdraw)]

  if any(isinf(t) for t in tbds)
    error(
      "Target parameter vector has infinite entries, which JuMP does not accept.",
    )
  end

  # Minimize first
  @objective(jm, Min, sum(pi[k] * tbds[k] for k in eachindex(pi)))
  lb, stlb = optsafe(jm)
  pilb = !isnan(lb) ? value.(pi) : fill(NaN, length(pi))

  # disable warm start so that Gurobi presolves the maximization
  !oss && set_optimizer_attribute(jm, "LPWarmStart", 0)

  # Now maximize
  @objective(jm, Max, sum(pi[k] * tbds[k] for k in eachindex(pi)))
  ub, stub = optsafe(jm)
  piub = !isnan(ub) ? value.(pi) : fill(NaN, length(pi))

  splb = SmoothModelParameter(sb, pilb)
  spub = SmoothModelParameter(sb, piub)

  return (bounds = (lb, ub), sp_at_bounds = (lb = splb, ub = spub))
end

# Numerical integration for limited info problem
function _compute_obseq_mat(
  sb::SmoothBasis,
  l::Int;
  quad::Bool = false,
  drop::Union{Nothing,Tuple{Int,Int},AbstractVector{<:Tuple{Int,Int}}} = nothing,
)
  bdraw = sb.bdraw
  nb = length(bdraw)
  _, _, jks = _rf_pairs(l; drop = drop)
  ncoeffs = length(jks)

  hmat = fill(NaN, (ncoeffs, nb))
  z_indices = _find_z_indices(sb)
  densvec = build_densvec(sb.d, sb.s)
  for col = 1:nb
    if quad
      hmat[:, col] = _get_all_rfcoeff(densvec[col], l, z_indices; drop = drop)
    else
      hmat[:, col] = _get_all_rfcoeff(bdraw[col], l, z_indices; drop = drop)
    end
  end

  return hmat
end

function _get_all_rfcoeff(
  bdraw_mat::Matrix{<:Real},
  l::Int,
  z_indices::Vector{Tuple{Int,Symbol}};
  drop::Union{Nothing,Tuple{Int,Int},AbstractVector{<:Tuple{Int,Int}}} = nothing,
)
  @assert l ≥ 0 "l must be nonnegative"
  ks, js, _ = _rf_pairs(l; drop = drop)
  [
    mean(
      WaldNum(bdraw_mat, z_indices; power = ks[t]) .*
      WaldDenom(bdraw_mat, z_indices; power = js[t]),
    ) for t in eachindex(ks)
  ]
end

function _get_all_rfcoeff(
  dists::Tuple{Vararg{MarginalOrShifter}},
  l::Int,
  z_indices::Vector{Tuple{Int,Symbol}};
  drop::Union{Nothing,Tuple{Int,Int},AbstractVector{<:Tuple{Int,Int}}} = nothing,
)
  @assert l ≥ 0 "l must be nonnegative"
  length(z_indices) != 1 &&
    error("_get_all_rfcoeff (quad) supports exactly one instrument")

  z_row, side = z_indices[1]
  B1d, B1s, Bz = dists[2], dists[4], dists[z_row]
  num_price_slope = side == :s ? B1d : B1s
  denom_price_slope = side == :s ? B1s : B1d
  sgn = side == :s ? -1 : 1

  ks, js, jks = _rf_pairs(l; drop = drop)
  coeffs = Vector{Float64}(undef, length(ks))

  for t in eachindex(ks)
    k = ks[t]  # k is the Q-power
    j = js[t]  # j is the P-power
    jk = jks[t]

    # compute ρ_{j, k}:
    coeffs[t] =
      sgn^j * (
        Bz isa ZoutmanShifter ?
        moment_mspline_zoutman_2d_cached(
          num_price_slope,
          denom_price_slope;
          j = j,
          k = k,
        ) :
        moment_mspline_cached(Bz, jk) * moment_mspline_2d_cached(
          num_price_slope,
          denom_price_slope;
          j = j,
          k = k,
        )
      )
  end

  return coeffs
end

# E[B^p] where B is a CubicMSpline random variable
function moment_mspline(d::CubicMSpline, p::Int)
  a, c = d.a, d.c
  integrand(x) = (x^p) * pdf(d, x)
  val, _ = QuadGK.quadgk(integrand, a, c)
  return val
end

# E[B1^k / (B1 + B2)^{j+k}] where B1 and B2 are CubicMSpline random variables
function moment_mspline_2d(B1::CubicMSpline, B2::CubicMSpline; j::Int, k::Int)
  a1, b1 = Distributions.minimum(B1), Distributions.maximum(B1)
  a2, b2 = Distributions.minimum(B2), Distributions.maximum(B2)

  # Inner integral over v for fixed u
  inner_integral(u) = begin
    integrand_v(v) = begin
      (u^k / (u + v)^(j + k)) * pdf(B2, v)
    end
    val, _ = QuadGK.quadgk(integrand_v, a2, b2)
    return val * pdf(B1, u)
  end

  # Outer integral over u
  I, _ = QuadGK.quadgk(inner_integral, a1, b1)
  return I
end

# computes \rho_{j,k} for tax instrument (demand or supply side)
# i.e. E[ (-B2)^(j+k) * B1^k / (B1 + B2)^(j+k) ]
function moment_mspline_zoutman_2d(
  B1::CubicMSpline,
  B2::CubicMSpline;
  j::Int,
  k::Int,
)
  a1, b1 = Distributions.minimum(B1), Distributions.maximum(B1)
  a2, b2 = Distributions.minimum(B2), Distributions.maximum(B2)

  # Inner integral over v (= B2) for fixed u (= B1)
  inner_integral(u) = begin
    integrand_v(v) = begin
      denom = (u + v)^(j + k)
      ((-v)^(j + k) * (u^k) / denom) * pdf(B2, v)
    end
    val, _ = QuadGK.quadgk(integrand_v, a2, b2)
    return val * pdf(B1, u)
  end

  I, _ = QuadGK.quadgk(inner_integral, a1, b1)
  return I
end

# Global caches for rfcoeff quadrature integrals
const MOM_CACHE = Dict{Tuple{CubicMSpline,Int},Float64}()
const MOM_2D_CACHE = Dict{Tuple{CubicMSpline,CubicMSpline,Int,Int},Float64}()
const MOM_ZOUT_2D_CACHE =
  Dict{Tuple{CubicMSpline,CubicMSpline,Int,Int},Float64}()

function moment_mspline_cached(d::CubicMSpline, p::Int)
  get!(MOM_CACHE, (d, p)) do
    moment_mspline(d, p)
  end
end

function moment_mspline_2d_cached(
  B1::CubicMSpline,
  B2::CubicMSpline;
  j::Int,
  k::Int,
)
  get!(MOM_2D_CACHE, (B1, B2, j, k)) do
    moment_mspline_2d(B1, B2; j = j, k = k)
  end
end

function moment_mspline_zoutman_2d_cached(
  B1::CubicMSpline,
  B2::CubicMSpline;
  j::Int,
  k::Int,
)
  get!(MOM_ZOUT_2D_CACHE, (B1, B2, j, k)) do
    moment_mspline_zoutman_2d(B1, B2; j = j, k = k)
  end
end

# Numerical integration for full info problem
"""
    _compute_obseq_mat(supp::Data, sb::SmoothBasis) → Matrix{Float64}

Build the observational-equivalence matrix `A` that maps basis weights `π` to
model-implied probabilities on the `(Q,P,Z)` support contained in `supp`.

For each joint basis component `k`, the function:
1. Uses the Sobol draws `sb.bdraw[k]`
2. Computes model-implied `(p,q)` at the grid's `Z`.
3. Fills column `k` with the proportion of draws where `(p ≤ P_i, q ≤ Q_i)` for
   each support row `i` (i.e., CDF at the support points).

The result is an `n_c x d_π` matrix where `n_c = nrow(supp.df)` and `d_π` is the
basis dimensions of sb.

# Arguments
- `supp::Data`: The support grid (as a `Data` struct) at which the CDF is matched.
- `sb::SmoothBasis`: Basis specification.

# Returns
- `Matrix{Float64}`: The obseq matrix `A` of size `(n_c, d_π)` where n_c is the
  number of support points and d_π is the basis dimension.

# Notes
- Two computation strategies:
  - **Option 1**: Iterate over all support rows if there are many unique `Z`.
  - **Option 2**: Pre-group by unique `Z` for speed when there are few groups.
"""
function _compute_obseq_mat(supp::Data, sb::SmoothBasis)
  bdraw = sb.bdraw
  nb, nd = length(bdraw), size(bdraw[1], 2) # retrieve basis dimension
  zmat, Q, P = Matrix(Z(supp)), q(supp), p(supp)
  zunique = unique(zmat, dims = 1) # unique Z values
  nz, nu, n = (size(bdraw[1], 1) - 4) ÷ 2, size(zunique, 1), length(Q)
  if (n / nu < 5) # OPTION 1: faster if many unique Z values
    z = zmat[:, 1:nz]
    hmat = fill(NaN, (length(Q), nb)) # pre-allocate array
    for k = 1:nb
      ep, eq = _get_pqvals(bdraw[k], z)
      hmat[:, k] = mean((eq .<= Q) .* (ep .<= P), dims = 2)
    end
  else # OPTION 2: faster if few unique Z values
    z = zunique[:, 1:nz]
    ep, eq, hmat = zeros(nu, nd, nb), zeros(nu, nd, nb), zeros(length(Q), nb) # pre-allocate arrays
    for k = 1:nb
      ep[:, :, k], eq[:, :, k] = _get_pqvals(bdraw[k], z)
    end

    for i = 1:nu
      idx = findall(vec(prod(zmat .== zunique[i, :]', dims = 2)))
      qmat =
        reshape(eq[i, :, :], nd, nb, 1) .<= reshape(Q[idx], 1, 1, length(idx))
      pmat =
        reshape(ep[i, :, :], nd, nb, 1) .<= reshape(P[idx], 1, 1, length(idx))

      hmat[idx, :] = reshape(mean(qmat .* pmat, dims = 1), nb, length(idx))'
    end
  end

  return hmat
end

# Compute Equilibrium Values of Price and Quantity
function _get_pqvals(b, z)
  zterms = _get_zterms(b[5:end, :], z)
  equilP =
    ((b[1, :] .- b[3, :])' .+ zterms.d .- zterms.s) ./ (b[2, :] .+ b[4, :])' # price
  equilQ = b[1, :]' .- b[2, :]' .* equilP .+ zterms.d # quantity

  return equilP, equilQ
end

# Recover Linear Functions of Zd and Zs (Respectively) from Model Specifications
function _get_zterms(bz, z)
  nrows = size(bz, 1)
  bzd = bz[1:2:nrows, :] # extract demand-side draws for instrument coefs
  bzs = bz[2:2:nrows, :] # supply-side
  return (d = z * bzd, s = z * bzs)
end
