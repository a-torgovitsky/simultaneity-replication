# Gurobi settings for fishsmooth
const FISHSMOOTH_GUROBI_BASE =
  Dict{String,Any}("OutputFlag" => 0, "NumericFocus" => 2)
const FISHSMOOTH_GUROBI_TIGHT = merge(
  FISHSMOOTH_GUROBI_BASE,
  Dict{String,Any}("FeasibilityTol" => 1e-9, "OptimalityTol" => 1e-9),
)

"""
    fishsmooth(; ndraws::Int,
                 exps::Vector{Symbol} = [:B1d, :B1s, :Z1, :all],
                 oss::Bool = false,
                 opt_settings::Dict,
                 dgp_opt_settings::Dict,
                 fallback_settings::Union{Nothing,Dict})

Bounds on the average slope of demand under smooth bases, in a DGP fit to the
fish market data (Figures 13 and SA.15).

- Calls `fishsmoothdgp` to fit the DGP, and computes its Wald estimand and the
  true value of the target.
- For each `exp` in `exps`, uses `fishsmoothlim` to compute limited-information
  bounds for a sequence of bases expanded along `exp`. For `exp = :all`, also
  uses `fishsmoothfull` to compute full-information bounds.

# Arguments
- `ndraws::Int`: Number of Sobol draws used for numerical integration.
- `exps::Vector{Symbol} = [:B1d, :B1s, :Z1, :all]`: Controls which slopes are
  expanded when doing basis expansions. Results for all specified exps are
  combined into a single DataFrame.
- `oss::Bool = false`: If `true`, use open source solvers (HiGHS) instead of Gurobi.
- `opt_settings::Dict`: Optimizer settings for the bounds problems. Default: for HiGHS
  (`oss = true`) just suppresses output; for Gurobi, `FISHSMOOTH_GUROBI_TIGHT`
  (no output, `NumericFocus = 2`, feasibility and optimality tolerances of 1e-9).
- `dgp_opt_settings::Dict`: Optimizer settings for fitting the DGP only. Default: for
  HiGHS, `opt_settings`; for Gurobi, `FISHSMOOTH_GUROBI_BASE` (default tolerances).
- `fallback_settings::Union{Nothing,Dict}`: If not `nothing`, a bounds problem that fails
  under `opt_settings` (e.g. `NUMERICAL_ERROR` at tight tolerances) is solved again with
  these settings, and its row has `fallback = true`. With `nothing` the results have no
  `fallback` column. Default: `nothing` for HiGHS, `FISHSMOOTH_GUROBI_BASE` for Gurobi.

# Returns
- `DataFrame` with one row per bound and columns `exp` (`:common` for the Wald
  estimand and the true value), `source` (`:WALD`, `:TRUE`, `:FULL`,
  `:FULL_GRID`, `:LIM`), `basisdim_lim`, `basisdim_full`, `iter`, `l` (`:LIM`
  rows), `lb`, `ub`, and `fallback` when `fallback_settings` is given.
"""
function fishsmooth(;
  ndraws::Int,
  exps::Vector{Symbol} = [:B1d, :B1s, :Z1, :all],
  oss::Bool = false,
  opt_settings::Dict = oss ? Dict("output_flag" => false) :
                       FISHSMOOTH_GUROBI_TIGHT,
  dgp_opt_settings::Dict = oss ? opt_settings : FISHSMOOTH_GUROBI_BASE,
  fallback_settings::Union{Nothing,Dict} = oss ? nothing :
                                           FISHSMOOTH_GUROBI_BASE,
)
  results = DataFrame()

  @info "Fitting DGP"
  sdgp = fishsmoothdgp(ndraws, oss, dgp_opt_settings)
  sp = sdgp.sp
  @info "Done fitting DGP"

  wald_est = Wald(sp; quad = true)
  @info "Wald estimand" wald_est
  push!(
    results,
    (; exp = :common, source = :WALD, lb = wald_est, ub = wald_est);
    cols = :union,
  )

  true_val = compute_tp(AvgSlopeOfDemand, sp; quad = true)
  @info "True AvgSlopeOfDemand" true_val
  push!(
    results,
    (; exp = :common, source = :TRUE, lb = true_val[1], ub = true_val[2]);
    cols = :union,
  )

  for exp in exps
    @info "Computing bounds for exp=$exp"

    if exp === :all
      @info "Computing smooth full info bounds" exp
      smoothfull_res =
        fishsmoothfull(exp, sp, ndraws, oss, opt_settings, fallback_settings)
      smoothfull_df = DataFrame(smoothfull_res)
      smoothfull_df.exp .= exp
      append!(results, smoothfull_df; cols = :union)
    end

    @info "Computing smooth limited info bounds" exp
    smoothlim_res = fishsmoothlim(exp, sp, oss, opt_settings, fallback_settings)
    smoothlim_df = DataFrame(smoothlim_res)
    smoothlim_df.exp .= exp
    append!(results, smoothlim_df; cols = :union)
  end

  # the fallback column is only meaningful when fallback settings were given
  fallback_settings === nothing && select!(results, Not(:fallback))

  return results
end
export fishsmooth

# Solve a bounds problem; if it throws and `fallback` settings are given, solve it
# again with those. Returns the result and whether the fallback was used.
function _bounds_fallback(fallback, args...; opt_settings, kwargs...)
  try
    return bounds(args...; opt_settings = opt_settings, kwargs...), false
  catch e
    (fallback === nothing || !(e isa ErrorException)) && rethrow()
    @warn "bounds failed; solving again with fallback settings" err = e.msg
    return bounds(args...; opt_settings = fallback, kwargs...), true
  end
end

"""
    fishsmoothlim(exp::Symbol,
                  sp::SmoothModelParameter,
                  oss::Bool,
                  opt_settings::Dict,
                  fallback::Union{Nothing,Dict} = nothing)

Compute *smooth limited-information bounds* on the average slope of demand,
using only reduced-form moments for a sequence of increasingly flexible smooth
bases.

- Loops over `iter = 0, ..., maxiter`, where `iter` indexes the number of basis
  expansion steps (`nexp`) applied to selected slope components (controlled by `exp`).
- For each `iter`, clears any cached moment computations (`MOM_CACHE`, `MOM_2D_CACHE`)
  and constructs a slope-only `SmoothBasis`:
  - `sb = _get_fishsmooth_basis(1; slope_only = true, exp = exp, nexp = iter)`.
- Loops over `l` from 1 to `maxl`:
  - Computes reduced-form moments `rfcoeffs = ReducedFormCoeff(sp, l; quad = true)`,
    where `l` controls the number of reduced-form moments/coefficients matched.
  - Solves the *limited-information* bounds problem, matching only reduced-form
    coefficients.

# Arguments
- `exp::Symbol`: Controls which slope components are refined when building
  nested bases; passed to `_get_fishsmooth_basis` (e.g. `:B1d`, `:B1s`, `:Z1`,
  or `:all`).
- `sp::SmoothModelParameter`: Fitted smooth parameter from `fishsmoothdgp`.
  Used to compute reduced-form coefficients via `ReducedFormCoeff`.
- `oss::Bool`: If `true`, use open source solvers (HiGHS).
- `opt_settings::Dict`: Optimizer settings to pass to bounds().
- `fallback`: Optimizer settings for a second attempt if a bounds problem fails.

# Returns
- `Vector{NamedTuple}`: Each element has fields
  - `source = :LIM`,
  - `basisdim_lim::Int`: Dimension of the slope-only basis (`length(sb)`),
  - `basisdim_full::Int`: Dimension of the full basis with the same expansion,
  - `l::Int`: Parameter that controls how many RF moments we match on.
  - `iter::Int`: Basis expansion index,
  - `lb`, `ub`: Bounds on E[B^D_P] under limited-information matching,
  - `fallback::Bool`: Whether the `fallback` settings were used.
"""
function fishsmoothlim(
  exp::Symbol,
  sp::SmoothModelParameter,
  oss::Bool,
  opt_settings::Dict,
  fallback::Union{Nothing,Dict} = nothing,
)
  res = NamedTuple[]

  maxiter = (exp == :B1d) ? 8 : (exp == :all) ? 5 : 10
  maxl = 5

  for iter = 0:1:maxiter
    empty!(MOM_CACHE)
    empty!(MOM_2D_CACHE)
    sb, _ = _get_fishsmooth_basis(
      # no Sobol draws needed: quadrature does all the integration
      1;
      slope_only = true,
      exp = exp,
      nexp = iter,
    )
    _, basisargs_full = _get_fishsmooth_basis(
      1;
      slope_only = false,
      exp = exp,
      nexp = iter,
      basisargs_only = true,
    )
    basisdim_full = _compute_basisdim(basisargs_full)

    for l = 1:maxl
      rfcoeffs = ReducedFormCoeff(sp, l; quad = true)
      r, fb = _bounds_fallback(fallback,
        sb,
        rfcoeffs,
        AvgSlopeOfDemand;
        obseq_tol = 0,
        quad = true,
        oss = oss,
        opt_settings = opt_settings,
      )
      lb = r.bounds[1]
      ub = r.bounds[2]
      @info "LIM bounds" exp l iter basisdim_lim = length(sb) basisdim_full =
        basisdim_full width = (ub - lb) bounds = (lb, ub)
      push!(
        res,
        (;
          source = :LIM,
          basisdim_lim = length(sb),
          basisdim_full = basisdim_full,
          l = l,
          iter = iter,
          lb = lb,
          ub = ub,
          fallback = fb,
        ),
      )
    end
  end
  return res
end

"""
    fishsmoothfull(exp::Symbol,
                   sp::SmoothModelParameter,
                   ndraws::Int,
                   oss::Bool,
                   opt_settings::Dict,
                   fallback::Union{Nothing,Dict} = nothing)

Compute *smooth full-information bounds* on the average slope of demand for the
fish data, for a sequence of increasingly flexible smooth bases.

- Loads the fish data and constructs an initial conditional CDF
  `fitcdf = ConditionalCDF(sp, data)` on the empirical support.
- For `iter = 0, ..., maxiter`:
  - Builds the basis with `iter` expansion steps along `exp`.
  - Solve the *full-information* bounds problem using the original data to define
    the CDF constraints.
  - Constructs a *partial grid* from roughly equally-spaced `P` and `Q` order
    statistics observed in the original data. Add grid points to the constraints
    and re-solve for the full information bounds.
- Returns a vector of `NamedTuple`s summarizing bounds by basis dimension and
  refinement iteration.

# Arguments
- `exp::Symbol`: Controls which slope components are refined (e.g. `:B1d`,
  `:B1s`, `:Z1`, or `:all`); passed to `_get_fishsmooth_basis`.
- `sp::SmoothModelParameter`: Baseline smooth parameter fitted in
  `fishsmoothdgp`.
- `ndraws::Int`: Number of draws used for any Sobol integration.
- `oss::Bool`: If `true`, use open source solvers (HiGHS).
- `opt_settings::Dict`: Optimizer settings to pass to bounds().
- `fallback`: Optimizer settings for a second attempt if a bounds problem fails.

# Returns
- `Vector{NamedTuple}`: with fields:
  - `source::Symbol`: `:FULL` (original data constraints) or `:FULL_GRID`
    (grid-augmented constraints),
  - `basisdim_lim::Int`: Dimension of the slope-only basis with the same expansion,
  - `basisdim_full::Int`: Basis dimension (`length(sb)`),
  - `iter::Int`: Basis expansion index,
  - `lb`, `ub`: Full-information bounds on E[B^D_P],
  - `fallback::Bool`: Whether the `fallback` settings were used.
"""
function fishsmoothfull(
  exp::Symbol,
  sp::SmoothModelParameter,
  ndraws::Int,
  oss::Bool,
  opt_settings::Dict,
  fallback::Union{Nothing,Dict} = nothing,
)

  data = fish_data()
  fitcdf = ConditionalCDF(sp, data)

  res = NamedTuple[]

  maxiter = 2

  for iter = 0:1:maxiter
    sb, _ = _get_fishsmooth_basis(
      ndraws;
      slope_only = false,
      exp = exp,
      nexp = iter,
    )
    sb_lim, _ =
      _get_fishsmooth_basis(1; slope_only = true, exp = exp, nexp = iter)

    if iter > 0
      # the fit DGP in the expanded basis, so the CDF uses sb's Sobol draws
      exp_pr = pushforward_pr(sp, sb)
      @assert isapprox(sum(exp_pr), sum(sp.pr))
      exp_sp = SmoothModelParameter(sb, exp_pr)
      fitcdf = ConditionalCDF(exp_sp, data)
    end

    r, fb = _bounds_fallback(fallback,
      sb,
      fitcdf,
      AvgSlopeOfDemand;
      obseq_tol = 0,
      quad = true,
      oss = oss,
      opt_settings = opt_settings,
    )
    lb = r.bounds[1]
    ub = r.bounds[2]
    @info "FULL bounds" exp iter = iter basisdim_lim = length(sb_lim) basisdim_full =
      length(sb) width = (ub - lb) bounds = (lb, ub)
    push!(
      res,
      (;
        source = :FULL,
        basisdim_lim = length(sb_lim),
        basisdim_full = length(sb),
        iter = iter,
        lb = lb,
        ub = ub,
        fallback = fb,
      ),
    )

    # get full info results with "partial grid" constraints
    fitcdf = ConditionalCDF(
      iter > 0 ? exp_sp : sp,
      data;
      grid = true,
      nquantiles = 15,
      append_orig = true,
    )
    r, fb = _bounds_fallback(fallback,
      sb,
      fitcdf,
      AvgSlopeOfDemand;
      obseq_tol = 0,
      quad = true,
      mem = true,
      oss = oss,
      opt_settings = opt_settings,
    )
    push!(
      res,
      (;
        source = :FULL_GRID,
        basisdim_lim = length(sb_lim),
        basisdim_full = length(sb),
        iter = iter,
        lb = r.bounds[1],
        ub = r.bounds[2],
        fallback = fb,
      ),
    )

  end
  return res
end

"""
    fishsmoothdgp(ndraws::Int, oss::Bool, opt_settings::Dict)

Fit a smooth model to the fish data under a B-spline basis.

- Constructs a smooth basis
  `sb = _get_fishsmooth_basis(ndraws)` over the coefficient components
  `(B0d, B1d, B0s, B1s, Z1)`.
- Fits a smooth model by least squares to the empirical CDF,
  `sp = fitmodel(ccdf, sb; fitmodel_args...)`, with the Wald and rectangle
  constraints set in `fitmodel_args`.

# Arguments
- `ndraws::Int`: Number of draws for Sobol-based integration.
- `oss::Bool`: If `true`, use open source solvers (HiGHS).
- `opt_settings::Dict`: Optimizer settings to pass to fitmodel.

# Returns
  - `sdgp::SmoothDGP`: Fitted smooth DGP containing the smooth parameter and
    empirical Z distributions.
"""
function fishsmoothdgp(ndraws::Int, oss::Bool, opt_settings::Dict)
  data = fish_data()
  ccdf = ConditionalCDF(data)
  sb, _ = _get_fishsmooth_basis(ndraws)
  fitmodel_args = (
    wald = true,
    wald_tol = 0.2,
    wald_data = data,
    rect = true,
    rect_buffer = (p = 0, q = 0),
    rect_tol = 1e-12,
  )
  sp =
    fitmodel(ccdf, sb; fitmodel_args..., oss = oss, opt_settings = opt_settings)
  return SmoothDGP(sp, data)
end

"""
    _compute_basisdim(basisargs::Dict)

Compute the basis dimension from basisargs without constructing the full SmoothBasis.
The dimension is the product of the lengths of all basis components.
"""
function _compute_basisdim(basisargs::Dict)
  dim = 1
  for (key, val) in basisargs
    if val isa AbstractVector
      dim *= length(val)
    else
      error("Unknown basisargs format for key $key: $(typeof(val))")
    end
  end
  return dim
end

"""
    _get_fishsmooth_basis(ndraws::Int;
                          slope_only::Bool = false,
                          exp::Union{Symbol,Nothing} = nothing,
                          nexp::Int = 0,
                          basisargs_only::Bool = false)

Construct the B-spline basis used in the fish market simulation over the
coefficient components `(B0d, B1d, B0s, B1s, Z1)`.

# Arguments
- `ndraws::Int`: Number of draws used for Sobol integration steps.
- `slope_only::Bool = false`: If `true`, forces intercept components `B0d` and
  `B0s` to be degenerate at zero (`Dirac(0)`), so that the basis only varies in
  the slope dimensions.
- `exp::Union{Symbol,Nothing} = nothing`: Controls which slope components are
  refined when `nexp > 0`. Permitted values are `:B1d`, `:B1s`, `:Z1`, or
  `:all`. If `nothing`, no refinement is applied.
- `nexp::Int = 0`: Number of expansion/refinement steps applied to the selected
  slope components. Each step refines the breakpoints.
- `basisargs_only::Bool = false`: If `true`, return only the breakpoints,
  without constructing the basis.

# Returns
- `(basis, basisargs)`: The `SmoothBasis` over the five components (`nothing`
  if `basisargs_only`) and the breakpoints of each component.
"""
function _get_fishsmooth_basis(
  ndraws::Int;
  slope_only::Bool = false,
  exp::Union{Symbol,Nothing} = nothing,
  nexp::Int = 0,
  basisargs_only::Bool = false,
)
  slope_ub = round(
    -(12 - 4) / (minimum(p(fish_data())) - maximum(p(fish_data()))),
    digits = 1,
  )

  basisargs = Dict{Symbol,BSplineBasisArg}(
    :B0d => slope_only ? [Dirac(0)] : collect(range(4, 12; length = 12)),
    :B0s => slope_only ? [Dirac(0)] : collect(range(4, 12; length = 12)),
    :B1d => collect(range(0, slope_ub; length = 9)),
    :B1s => collect(range(0.01, 1.5; length = 2)),
    :Z1 => collect(range(-1, 0; length = 2));
  )

  # apply expansions
  if nexp > 0 && exp !== nothing
    @assert exp in (:B1d, :B1s, :Z1, :all)

    slopes = exp === :all ? (:B1d, :B1s, :Z1) : (exp,)

    for slope in slopes
      bp = basisargs[slope]
      @assert bp isa AbstractVector{<:Real}
      for _ = 1:nexp
        bp = refine_once(bp)
      end
      basisargs[slope] = bp
    end
  end

  # return early if only basisargs are needed (skip expensive basis construction)
  if basisargs_only
    return nothing, basisargs
  end

  basis = _get_bspline_basis(basisargs...; num_bdraws = ndraws)
  return basis, basisargs
end
