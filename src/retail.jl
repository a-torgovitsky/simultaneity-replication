function _get_retail_basis(
  data::Union{Nothing,Data} = nothing;
  full::Bool = true,
  zoutman::Bool = false,
)
  full && data === nothing && error("data must be provided when full = true")
  z_arg = zoutman ? ZoutmanShifter() : collect(range(-12, 0; length = 12))

  int_basis = if full
    qcover = 0.90 # share of log quantities inside the intercept support
    α = (1.0 - qcover) / 2
    int_lo = quantile(q(data), α)
    int_hi = quantile(q(data), 1.0 - α)
    @info "Intercept support" qcover int_lo int_hi
    collect(range(int_lo, int_hi; length = 2))
  else
    [Dirac(0)]
  end

  _get_bspline_basis(
    :B0d => int_basis,
    :B0s => int_basis,
    :B1d => collect(range(0, 5; length = 7)),
    :B1s => collect(range(3, 14; length = 7)),
    :Z1 => z_arg;
    num_bdraws = 100,
  )

end

function _get_retail_tp(
  name::Symbol;
  r0::Real = 0.072,
  r1::Union{Nothing,Real} = nothing,
)
  name === :bdp && return AvgSlopeOfDemand
  name === :bsp && return AvgSlopeOfSupply
  name === :micd && return x -> MarginalIncidence(x, r0)
  name === :mdwl && return x -> MarginalDeadweightLoss(x, r0)
  if name === :dicd
    r1 === nothing && throw(ArgumentError("r1 must be provided for :dicd"))
    return x -> DiscreteIncidence(x, r0, r1)
  end
  if name === :ddwl
    r1 === nothing && throw(ArgumentError("r1 must be provided for :ddwl"))
    return x -> DiscreteDeadweightLoss(x, r0, r1)
  end
  throw(
    ArgumentError(
      "Invalid name=$(repr(name)). Must be one of: :bdp, :bsp, :micd, :mdwl, :dicd, :ddwl",
    ),
  )
end

# retail-specific id for a given results file
function _rid(;
  i::Union{Nothing,Int} = nothing,
  l::Union{Nothing,Int} = nothing,
  κ::Union{Nothing,Real} = nothing,
  tp::Union{Nothing,Symbol} = nothing,
  r1::Union{Nothing,Real} = nothing,
  zoutman::Union{Nothing,Bool} = nothing,
  drop::Union{Nothing,Symbol} = nothing,
  pweight::Union{Nothing,Bool} = nothing,
  pen::Union{Nothing,Bool} = nothing,
)
  parts = (
    i === nothing ? nothing : "i$(i)",
    l === nothing ? nothing : "l$(l)",
    κ === nothing ? nothing : "kap$(κ)",
    tp === nothing ? nothing :
    (r1 === nothing ? string(tp) : "$(string(tp))$(r1)"),
    zoutman === nothing ? nothing : "z$(Int(zoutman))",
    drop === nothing ? nothing : "d$drop",
    pweight === nothing ? nothing : "w$(Int(pweight))",
    pen === nothing ? nothing : "p$(Int(pen))",
  )

  return join((s for s in parts if s !== nothing), "_")
end

function _get_retail_drop(drop::Symbol, l::Int)
  @assert l > 0 "l must be positive"
  drop === :none && return nothing

  if drop === :onlyq
    # all (j,k) with j = 0 and j+k ≤ l, except (0,1), which is always kept
    return [(0, k) for k = 2:l]
  else
    error("Invalid drop: $(drop). Expected :none or :onlyq.")
  end
end


# get retail logical bounds
function retail_logical(
  tname::Symbol,
  out::String;
  r1::Union{Nothing,Real} = nothing,
  quad::Bool = true,
)
  sb = _get_retail_basis(; full = false)

  t_logbounds = @elapsed r_log =
    bounds(sb, nothing, _get_retail_tp(tname; r1 = r1); quad = quad)
  lb, ub = r_log.bounds
  @info "Logical Results" lb, ub, t_logbounds
  results = DataFrame([(;
    target = tname,
    (r1 === nothing ? (;) : (; r1 = r1))...,
    source = :LOG,
    basisdim = length(sb),
    lb = lb,
    ub = ub,
  )])
  rid = _rid(; tp = tname, r1 = r1)
  CSV.write("$out/logical_$rid.csv", results)
end
export retail_logical

function retail_precompute(out::String; ny::Int, nz::Int)
  @info "load retail data"
  data = retail_data()

  @info "build ccdf"
  t_ccdf = @elapsed begin
    ccdf = ConditionalCDF(data; ny = ny, nz = nz)
  end
  @info "Built ConditionalCDF (ny = $ny, nz = $nz) in $(t_ccdf / 60) minutes"
  @info "Support size: $(length(ccdf.pr)). Expected support size: $(ny^2 * nz)"

  @save "$out/data_full.jld2" ccdf

  # save grid of CDF evaluation points
  CSV.write(
    "$out/fitmodel_grid.csv",
    hcat(ccdf.supp.df, DataFrame(pr = ccdf.pr)),
  )
end
export retail_precompute

# `rfmethod` is :raw (default) or :residual; see RF_METHODS in rfcoeff.jl.
function retail_precompute(
  l::Int,
  drop::Symbol,
  out::String;
  rfmethod::Symbol = :raw,
)
  @info "load retail data"
  data = retail_data()

  to_drop = _get_retail_drop(drop, l)

  @info "compute reduced form moments: l = $l, method = $rfmethod"
  t_rfcoeff = @elapsed begin
    rfcoeff = ReducedFormCoeff(data, l; drop = to_drop, method = rfmethod)
  end
  @info "Built ReducedFormCoeff in $(t_rfcoeff / 60) minutes"

  # precompute rfcov for later
  @info "compute reduced form covariance matrix: l = $l"
  t_rfcov = @elapsed begin
    rfcov = ReducedFormCov(
      data,
      l;
      cluster = :module_by_county,
      drop = to_drop,
      method = rfmethod,
    )
  end
  @info "Built ReducedFormCov in $(t_rfcov / 60) minutes"

  rid = _rid(; l = l, drop = drop)
  @save "$out/data_lim_$rid.jld2" rfcoeff rfcov
end

# get c_star and best-fit DGP (full info)
function retail_fit(
  zoutman::Bool,
  in::String,
  out::String;
  bar::Bool = true,
  method::Symbol = :aux,
  pen::Bool,
  pen_lambda::Real,
)
  @info "load retail data"
  data = retail_data()
  sb = _get_retail_basis(data; zoutman = zoutman)
  @load "$in/data_full.jld2" ccdf

  @info "fit model"
  t_fitmodel = @elapsed begin
    sp, c_star, _ = fitmodel(
      ccdf,
      sb;
      diagnostic = true,
      method = method,
      bar = bar,
      pen = pen,
      pen_lambda = pen_lambda,
    )
  end
  @info "fitmodel succeeded in $(t_fitmodel / 60) minutes" criterion = c_star

  # save intermediate outputs for estimation
  rid_out = _rid(; zoutman = zoutman, pen = pen)
  @save "$out/inter_full_$rid_out.jld2" sp c_star
end
export retail_fit

# get c_star and best-fit DGP (limited info)
function retail_fit(
  l::Int,
  drop::Symbol,
  pweight::Bool,
  zoutman::Bool,
  in::String,
  out::String;
  # here i, pen only used when working with simulated data (hence optional)
  i::Union{Nothing,Int} = nothing,
  pen::Union{Nothing,Bool} = nothing,
  method::Symbol = :aux,
  bar::Bool = true,
  quad::Bool = true,
)
  sim = i isa Int
  sb = _get_retail_basis(; full = false, zoutman = zoutman)

  @info "load limited info data"
  rid_in = _rid(;
    i = i,
    l = l,
    drop = drop,
    # data only has zoutman suffix if it was simulated from a DGP
    zoutman = sim ? zoutman : nothing,
    pen = pen,
  )
  @load "$in/data_lim_$rid_in.jld2" rfcoeff rfcov

  to_drop = _get_retail_drop(drop, l)
  @info "fit model (limited info)"
  t_fitmodel = @elapsed begin
    sp, c_star, _ = fitmodel(
      rfcoeff,
      sb;
      diagnostic = true,
      method = method,
      bar = bar,
      drop = to_drop,
      quad = quad,
      (pweight ? (; pweight = rfcov) : (;))...,
    )
  end
  @info "fitmodel (limited info) succeeded in $(t_fitmodel / 60) minutes" criterion =
    c_star

  # save intermediate outputs for estimation
  rid_out = _rid(;
    i = i,
    l = l,
    zoutman = zoutman,
    drop = drop,
    pweight = pweight,
    pen = pen,
  )
  @save "$out/inter_lim_$rid_out.jld2" sp c_star
end

# get lim info sharp bounds from full info DGP
function retail_pop(
  l::Int,
  tname::Symbol,
  drop::Symbol,
  zoutman::Bool,
  in::String,
  out::String;
  bar::Bool = true,
  quad::Bool = true,
  pen::Bool = false,
)
  sb = _get_retail_basis(; full = false, zoutman = zoutman)
  rid_in = _rid(; zoutman = zoutman, pen = pen)
  rid_out = _rid(; l = l, tp = tname, zoutman = zoutman, drop = drop, pen = pen)
  to_drop = _get_retail_drop(drop, l)

  @load "$in/inter_full_$rid_in.jld2" sp

  # get population bounds matching on lim info moments implied by full info sp
  fit_rfcoeff = ReducedFormCoeff(sp, l; quad = quad, drop = to_drop)
  t_bounds = @elapsed r = bounds(
    sb,
    fit_rfcoeff,
    _get_retail_tp(tname);
    bar = bar,
    quad = quad,
    drop = to_drop,
  )
  lb, ub = r.bounds
  @info "Limited Info Results (Population, Full Model)" l, lb, ub, t_bounds / 60
  results = DataFrame([(;
    target = tname,
    source = :LIM_FULL_POP,
    basisdim = length(sb),
    l = l,
    lb = lb,
    ub = ub,
    zoutman = zoutman,
    drop = drop,
    pen = pen,
  )])
  CSV.write("$out/pop_lim_$rid_out.csv", results)
end
export retail_pop

# run estimation (limited info)
function retail_est(
  l::Int,
  κ::Union{Nothing,Real},
  tname::Symbol,
  drop::Symbol,
  pweight::Bool,
  zoutman::Bool,
  in::String,
  indata::String,
  out::String;
  r1::Union{Nothing,Real} = nothing,
  i::Union{Nothing,Int} = nothing,
  pen::Union{Nothing,Bool} = nothing,
  inkap::Union{Nothing,String} = nothing,
  method::Symbol = :aux,
  bar::Bool = true,
  quad::Bool = true,
)
  sim = i isa Int # check if we're working with simulated or original data
  opt = isnothing(κ) # check if we're estimating bounds with an optimal kappa
  sb = _get_retail_basis(; full = false, zoutman = zoutman)
  rid_in = _rid(;
    i = i,
    l = l,
    zoutman = zoutman,
    drop = drop,
    pweight = pweight,
    pen = sim ? pen : nothing,
  )
  rid_indata = _rid(;
    i = i,
    l = l,
    drop = drop,
    zoutman = sim ? zoutman : nothing,
    pen = sim ? pen : nothing,
  )
  rid_out = _rid(;
    i = i,
    l = l,
    κ = κ,
    tp = tname,
    r1 = r1,
    zoutman = zoutman,
    drop = drop,
    pweight = pweight,
    pen = pen,
  )
  to_drop = _get_retail_drop(drop, l)

  @load "$in/inter_lim_$rid_in.jld2" c_star
  @load "$indata/data_lim_$rid_indata.jld2" rfcoeff rfcov

  # if kappa is nothing, load opt kappa
  # for discrete targets, use the corresponding marginal target's opt kappa
  if opt
    kap_tname = tname === :dicd ? :micd : tname === :ddwl ? :mdwl : tname
    rid_inkap = _rid(;
      i = i,
      l = l,
      κ = κ,
      tp = kap_tname,
      zoutman = zoutman,
      drop = drop,
      pweight = pweight,
      pen = pen,
    )
    @load "$inkap/opt_kappa_$rid_inkap.jld2" opt_kappa
    κ = opt_kappa
  end

  run_bounds(use_bar) = bounds(
    sb,
    rfcoeff,
    _get_retail_tp(tname; r1 = r1);
    c_star = c_star,
    κ = (10.0^κ, 10.0^κ),
    method = method,
    bar = use_bar,
    quad = quad,
    drop = to_drop,
    (pweight ? (; pweight = rfcov) : (;))...,
  )
  # if the homogeneous barrier (bar = true) fails, solve once more without it
  t_bounds = @elapsed r = try
    run_bounds(bar)
  catch e
    bar || rethrow()
    @warn "bounds failed with BarHomogeneous; solving without it" exception =
      e
    run_bounds(false)
  end
  lb, ub = r.bounds
  @info "Limited Info Results" l, κ, lb, ub, t_bounds / 60
  results = DataFrame([(;
    target = tname,
    (r1 === nothing ? (;) : (; r1 = r1))...,
    source = opt ? :LIM_EST_OPT : :LIM_EST,
    basisdim = length(sb),
    (sim ? (; i = i) : (;))..., # add an i col only if we're using simulated data
    l = l,
    kappa = κ,
    lb = lb,
    ub = ub,
    zoutman = zoutman,
    drop = drop,
    pweight = pweight,
  )])
  CSV.write("$out/est_lim_$rid_out.csv", results)
end
export retail_est

# run inference (limited info)
function retail_inf(
  l::Int,
  tname::Symbol,
  drop::Symbol,
  zoutman::Bool,
  indata::String,
  out::String;
  r1::Union{Nothing,Real} = nothing,
  alpha::Real = 0.05,
  quad::Bool = true,
)
  sb = _get_retail_basis(; full = false, zoutman = zoutman)
  rid_indata = _rid(; l = l, drop = drop)
  rid_out = _rid(; l = l, tp = tname, r1 = r1, drop = drop, zoutman = zoutman)
  to_drop = _get_retail_drop(drop, l)

  @load "$indata/data_lim_$rid_indata.jld2" rfcoeff rfcov

  t_bounds = @elapsed r = bounds(
    sb,
    rfcoeff,
    rfcov,
    _get_retail_tp(tname; r1 = r1);
    alpha = alpha,
    quad = quad,
    drop = to_drop,
  )
  lb, ub = r.bounds
  @info "Limited Info Inference Results" l, lb, ub, t_bounds / 60
  results = DataFrame([(;
    target = tname,
    (r1 === nothing ? (;) : (; r1 = r1))...,
    source = :LIM_INF,
    basisdim = length(sb),
    l = l,
    lb = lb,
    ub = ub,
    zoutman = zoutman,
    drop = drop,
  )])
  CSV.write("$out/inf_lim_$rid_out.csv", results)
end
export retail_inf

function retail_agg(in::String)
  prefixes = ("pop_lim", "logical", "est_lim", "inf_lim")
  files = filter(readdir(in; join = true)) do f
    endswith(f, ".csv") && any(p -> startswith(basename(f), p), prefixes)
  end

  res_agg = reduce(
    (a, b) -> append!(a, b; cols = :union),
    CSV.read.(files, Ref(DataFrame));
    init = DataFrame(),
  )

  # Only sort by columns that exist
  sort_cols =
    filter(c -> hasproperty(res_agg, c), [:target, :l, :source, :kappa])
  sort!(res_agg, sort_cols)

  outstamp = generate_timestamp()
  CSV.write("$(dirname(in))/retail-res-$outstamp.csv", res_agg)
end
export retail_agg

# Helpers for optimal kappa procedure only
# simulate reduced form moments from a full info DGP.
function retail_sim_data(
  i::Int,
  l::Int,
  drop::Symbol,
  zoutman::Bool,
  pen::Bool,
  in::String,
  out::String;
  rfmethod::Symbol = :raw,
)
  data = retail_data()
  rid_in = _rid(; zoutman = zoutman, pen = pen)
  rid_out = _rid(; i = i, l = l, drop = drop, zoutman = zoutman, pen = pen)
  to_drop = _get_retail_drop(drop, l)

  @load "$in/inter_full_$rid_in.jld2" sp

  n = nrow(data.df)
  @info "Construct SmoothDGP and draw data from full info model (n=$n)"
  t_simdata = @elapsed begin
    sdgp = SmoothDGP(sp, data)
    sim_data = draw_data(sdgp; n = n, rng = Xoshiro(i))
  end
  @info "Simulated data in $(t_simdata / 60) minutes"

  @info "compute reduced form moments from sim data: l = $l"
  t_rfcoeff = @elapsed begin
    rfcoeff = ReducedFormCoeff(sim_data, l; drop = to_drop, method = rfmethod)
  end
  @info "Built ReducedFormCoeff in $(t_rfcoeff / 60) minutes"

  # precompute rfcov for later
  @info "compute reduced form covariance matrix from sim data: l = $l"
  t_rfcov = @elapsed begin
    rfcov = ReducedFormCov(
      sim_data,
      l;
      cluster = nothing,
      drop = to_drop,
      method = rfmethod,
    )
  end
  @info "Built ReducedFormCov in $(t_rfcov / 60) minutes"

  @save "$out/data_lim_$rid_out.jld2" rfcoeff rfcov
end
export retail_sim_data

# Find and save optimal kappa values
function retail_sim_agg(
  l::Int,
  tname::Symbol,
  drop::Symbol,
  pweight::Bool,
  zoutman::Bool,
  pen::Bool,
  in::String,
  inpop::String,
  out::String,
)
  rid_in = _rid(;
    l = l,
    tp = tname,
    zoutman = zoutman,
    drop = drop,
    pweight = pweight,
    pen = pen,
  )
  rid_inpop =
    _rid(; l = l, tp = tname, zoutman = zoutman, drop = drop, pen = pen)
  rid_out = rid_in

  # rid_in = "l{l}_{tname}_z{zoutman}_d{drop}_w{pweight}_p{pen}"
  # est_lim filenames insert kap between l and tname:
  # "est_lim_i{i}_l{l}_kap{κ}_{tname}_z{zoutman}_d{drop}_w{pweight}_p{pen}.csv"
  l_part, rest_part = split(rid_in, "_"; limit = 2)
  files = filter(readdir(in; join = true)) do f
    bn = basename(f)
    endswith(bn, ".csv") &&
      startswith(bn, "est_lim_i") &&
      contains(bn, "_$(l_part)_kap") &&
      endswith(bn, "_$(rest_part).csv")
  end

  isempty(files) && error(
    "No sim data estimation CSV files found in $in matching rid_in=$rid_in",
  )

  res_agg = reduce(
    (a, b) -> append!(a, b; cols = :union),
    CSV.read.(files, Ref(DataFrame));
    init = DataFrame(),
  )

  if !all(==("LIM_EST"), string.(res_agg.source))
    error(
      "Expected source = LIM_EST for all rows, got: $(unique(string.(res_agg.source)))",
    )
  end
  for col in (:i, :kappa)
    (!hasproperty(res_agg, col) || any(ismissing, res_agg[!, col])) && error(
      "Column $col is missing or contains missing values in aggregated results",
    )
  end

  # check there are no missing bounds
  for col in (:lb, :ub)
    bad = res_agg[ismissing.(res_agg[!, col]), :]
    isempty(bad) || error(
      "Column $col has $(nrow(bad)) missing value(s):\n$(sprint(show, bad; context = :compact => false))",
    )
  end

  # check that bounds weakly tighten as kappa increases
  # (allow small numerical violations)
  mono_atol = 1e-3
  for df_i in groupby(res_agg, :i)
    sorted = sort(df_i, :kappa)
    i_val = first(df_i.i)
    rows = sprint(
      show,
      sorted[:, [:i, :kappa, :lb, :ub]];
      context = :compact => false,
    )
    all(diff(sorted.lb) .>= -mono_atol) ||
      error("lb is not weakly increasing in kappa for i = $i_val:\n$rows")
    all(diff(sorted.ub) .<= mono_atol) ||
      error("ub is not weakly decreasing in kappa for i = $i_val:\n$rows")
  end

  pop_lim = CSV.read("$inpop/pop_lim_$rid_inpop.csv", DataFrame)
  pop_lb = only(pop_lim.lb)
  pop_ub = only(pop_lim.ub)

  mse_by_kappa = combine(groupby(res_agg, :kappa)) do df
    rmse_lb = sqrt(mean((df.lb .- pop_lb) .^ 2))
    rmse_ub = sqrt(mean((df.ub .- pop_ub) .^ 2))
    (;
      n = nrow(df),
      rmse = rmse_lb + rmse_ub,
      rmse_lb = rmse_lb,
      rmse_ub = rmse_ub,
      std_lb = std(df.lb),
      std_ub = std(df.ub),
      mean_lb = mean(df.lb),
      mean_ub = mean(df.ub),
      bias_lb = mean(df.lb) - pop_lb,
      bias_ub = mean(df.ub) - pop_ub,
    )
  end
  insertcols!(
    mse_by_kappa,
    :l => l,
    :target => tname,
    :drop => drop,
    :pweight => pweight,
    :zoutman => zoutman,
  )

  opt_kappa = mse_by_kappa.kappa[argmin(mse_by_kappa.rmse)]
  @info "Optimal kappa" opt_kappa
  @save "$out/opt_kappa_$rid_out.jld2" opt_kappa
  CSV.write("$out/mse_by_kappa_$rid_out.csv", mse_by_kappa)

end
export retail_sim_agg


# formatting and export of optimal kappa results table
function _normalize_l!(df::DataFrame)
  if "l" in names(df)
    return df
  elseif "k" in names(df)
    @warn "Column 'k' found instead of 'l' — results were produced with an older version. Rerun if possible."
    rename!(df, :k => :l)
    return df
  else
    error("Results CSV has neither an 'l' nor a 'k' column.")
  end
end

# Paper Table 2. Panel A is the constant-coefficient benchmark from `tsls()`;
# Panel B is the random coefficient bounds and CIs from the results in `df`.
function retail_opt_kappa_table(
  df::DataFrame,
  io::IO;
  tsls_res::DataFrame,
  specs::Vector{Tuple{Bool,Int}} = [(false, 1), (true, 1), (false, 2), (true, 2)],
  drop::Symbol = :onlyq,
  pweight::Bool = true,
  tol::Float64 = 1e-6,
)
  targets = ["bdp", "bsp", "micd", "mdwl"]
  target_labels = ["\$E[B^{d}_{p}]\$", "\$E[B^{s}_{p}]\$", "ICD", "DWL"]

  function lookup(;
    source::Symbol,
    target::String,
    zoutman::Union{Bool,Nothing} = nothing,
    l::Union{Int,Nothing} = nothing,
    drop::Union{String,Nothing} = nothing,
    pweight::Union{Bool,Nothing} = nothing,
  )
    fields = (; source = string(source), target, zoutman, l, drop, pweight)
    filters = [
      r -> isequal(getproperty(r, col), val) for
      (col, val) in pairs(fields) if val !== nothing
    ]
    rows = filter(r -> all(f(r) for f in filters), df)
    isempty(rows) && error(
      "No matching row:" *
      join(" $col=$val" for (col, val) in pairs(fields) if val !== nothing),
    )
    only(rows)
  end

  fmt_star(x::Real, star::Bool) = star ? _fmt2dp(x) * "^{*}" : _fmt2dp(x)

  # An interval in math mode, with an asterisk on an end equal to the
  # logical bound
  function fmt_interval(open, close, lb, ub, log_lb, log_ub)
    bind_lb = abs(lb - log_lb) <= tol
    bind_ub = abs(ub - log_ub) <= tol
    "\$" *
    open *
    fmt_star(lb, bind_lb) *
    ",\\," *
    fmt_star(ub, bind_ub) *
    close *
    "\$"
  end

  # Estimate (or bounds) above its confidence interval
  estci(est::String, ci::String) = "\\estci{$est}{$ci}"

  # Exclusions, moments, then one cell per target; the last ends the row
  function print_row(exc_label, info_label, cells)
    println(io, exc_label)
    println(io, "& ", info_label)
    for (i, cell) in enumerate(cells)
      println(io, "& ", cell, i == length(cells) ? " \\\\" : "")
    end
  end

  function print_panel_heading(title)
    println(io, "\\multicolumn{6}{@{}l}{\\textbf{$title}} \\\\")
    println(io, "\\cmidrule(lr){1-6}")
  end

  println(io, "\\newcommand{\\estci}[2]{%")
  println(io, "  \\begin{tabular}[t]{@{}c@{}}")
  println(io, "    #1\\\\[-0.08em]")
  println(io, "    #2")
  println(io, "  \\end{tabular}%")
  println(io, "}")
  println(io)
  println(io, "\\begin{tabular*}{\\textwidth}{%")
  println(
    io,
    "  @{}l@{\\hspace{1.0em}}l@{\\hspace{1.8em}\\extracolsep{\\fill}}cccc@{}}",
  )
  println(io, "\\toprule")
  println(io, "\\multicolumn{2}{c}{Specification}")
  println(io, "& \\multicolumn{4}{c}{Target parameters} \\\\")
  println(io, "\\cmidrule(lr){1-2} \\cmidrule(lr){3-6}")
  print_row("Exclusions", "Moments", target_labels)
  println(io, "\\midrule")

  # Panel A: point estimates with 95% CIs
  print_panel_heading("Panel A. Constant coefficient benchmark")
  zq = quantile(Normal(), 0.975)
  cells_a = map(targets) do tgt
    row = only(filter(r -> Symbol(r.type) == Symbol(tgt), eachrow(tsls_res)))
    lb, ub = row.coef - zq * row.se, row.coef + zq * row.se
    estci(
      "\$" * _fmt2dp(row.coef) * "\$",
      "\$(" * _fmt2dp(lb) * ",\\," * _fmt2dp(ub) * ")\$",
    )
  end
  print_row("Standard + Ramsey", "IV", cells_a)
  println(io)
  println(io, "\\addlinespace[0.9em]")
  println(io, "\\midrule")

  # Panel B: bounds with 95% CIs. More space between rows where the moments
  # change than where only the exclusions do.
  print_panel_heading("Panel B. Random coefficient bounds")
  for (i, (z, l)) in enumerate(specs)
    if i > 1
      println(io)
      gap = l == specs[i-1][2] ? "0.35em" : "0.65em"
      println(io, "\\addlinespace[$gap]")
    end
    exc_label = z ? "Standard + Ramsey" : "Standard only"
    info_label = "\$(j+k \\leq $l)\$"
    cells = String[]
    for tgt in targets
      est_row = lookup(;
        source = :LIM_EST_OPT,
        target = tgt,
        zoutman = z,
        l = l,
        drop = string(drop),
        pweight = pweight,
      )
      inf_row = lookup(;
        source = :LIM_INF,
        target = tgt,
        zoutman = z,
        l = l,
        drop = string(drop),
      )
      log_row = lookup(; source = :LOG, target = tgt)
      push!(
        cells,
        estci(
          fmt_interval("[", "]", est_row.lb, est_row.ub, log_row.lb, log_row.ub),
          fmt_interval("(", ")", inf_row.lb, inf_row.ub, log_row.lb, log_row.ub),
        ),
      )
    end
    print_row(exc_label, info_label, cells)
  end

  println(io, "\\bottomrule")
  println(io, "\\end{tabular*}")
end

# Write Table 2 for a results CSV: `<base>.tex` for the paper and a compiled
# `<base>-view.tex` to look at. Panel A comes from `tsls()` on the retail data.
function retail_opt_kappa_table(
  in::AbstractString;
  tsls_res::DataFrame = tsls(),
)
  df = CSV.read(in, DataFrame)
  _normalize_l!(df)
  base = first(splitext(in))
  gen = (d, io) -> retail_opt_kappa_table(d, io; tsls_res = tsls_res)

  _table_runner(gen, df, "$(base).tex")
  _table_runner(
    gen,
    df,
    "$(base)-view.tex";
    standalone = :table,
    _paper_table_meta()...,
    caption = "Estimates of average elasticities and welfare",
    label = "tab:target_params_combined",
    # The paper's notes, refs included; the refs resolve only in the paper
    notes = join(
      [
        "Panel A reports linear IV estimates and implied consumer incidence (ICD) and deadweight loss (DWL).",
        "Panel B reports estimated bounds under the linear random coefficients model; see Appendix \\ref{sec:application-details} for details on implementation.",
        "In Panel A, round brackets denote 95\\% cluster-robust confidence intervals.",
        "In Panel B, square brackets denote estimated bounds and round brackets denote 95\\% cluster-robust confidence intervals.",
        "Consumer incidence and deadweight loss are evaluated at a baseline total sales tax rate of 7.2 percent.",
        "An asterisk indicates a bound that is equal to the logical bound constructed without using the data, which is determined by the supports of the basis (Appendix \\ref{subsec:app-sales-basis}).",
      ],
      "\n",
    ),
  )
  compile_latex("$(base)-view.tex")
end
export retail_opt_kappa_table
