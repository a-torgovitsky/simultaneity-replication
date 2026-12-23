function retailsummary(resultsdir::AbstractString)
  for f in [summary_stats, retail_rfcoeff]
    retail_maketable(f, resultsdir)
  end
end
export retailsummary

function retail_maketable(f::Function, resultsdir::AbstractString)
  results = f()
  fname = string(nameof(f))
  table_gen = getfield(@__MODULE__, Symbol("_" * fname * "_table"))
  meta = getfield(@__MODULE__, Symbol("_" * fname * "_table_meta"))()

  outpath = joinpath(resultsdir, fname * ".tex")
  _table_runner(table_gen, results, outpath; meta...)

  sfn = joinpath(resultsdir, fname * "-view.tex")
  _table_runner(table_gen, results, sfn; standalone = :table, meta...)
  compile_latex(sfn)
end

_fmt2dp(x::Real) = @sprintf("%.2f", x)

function _retail_latex_labels()
  Dict(
    :sample_window => "Sample window",
    :module => "Modules",
    :county => "Counties",
    :time => "Biennial periods",
    :obs => "Observations",
    :p => "Consumer price (\$P\$)",
    :exp => "Before-tax price (\$P - Z\$)",
    :q => "Quantity (\$Q\$)",
  )
end

_fmt_count(n::Integer) =
  reverse(join(join.(Iterators.partition(reverse(string(n)), 3)), ","))

# ── summary_stats ─────────────────────────────────────────────────────────────

# Table SA.3: the size of the estimation sample (Panel A) and the reduced form
# estimates (Panel B)
function summary_stats(; cluster::Union{Symbol,Nothing} = :module_by_county)
  df = retail_data(; raw = true).df

  # Rows are two-year changes dated by their end year, so the first one
  # starts two years before the earliest year
  yr_min, yr_max = minimum(df.year) - 2, maximum(df.year)
  count_df = DataFrame(
    type = [:sample_window, :module, :county, :time, :obs],
    n = Any[
      "$(yr_min)--$(yr_max)",
      length(unique(df.product_module_code)),
      length(unique(df.county)),
      length(unique(df.cal_time)),
      nrow(df),
    ],
  )

  # Reduced form regressions of P, the before-tax price (exp) and Q on Z
  rf_df = retail_data().df
  vc = cluster === nothing ? Vcov.robust() : Vcov.cluster(cluster)
  rf_rows = DataFrame(
    map([:p, :exp, :q]) do dep
      res = reg(rf_df, FormulaTerm(term(dep), (ConstantTerm(1), term(:z))), vc)
      (type = dep, coef = coef(res)[end], se = stderror(res)[end])
    end,
  )

  return vcat(count_df, rf_rows; cols = :union)
end
export summary_stats

function _summary_stats_table_meta()
  (
    _paper_table_meta()...,
    caption = "Estimation sample and reduced form estimates",
    label = "tab:sample_and_idvar",
    # The paper's notes; the ref resolves only in the paper
    notes = "See Section \\ref{sec:data-construction} for definitions and details.",
  )
end

function _summary_stats_table(results::DataFrame, io::IO)
  labels = _retail_latex_labels()
  row_of(typ) = only(filter(r -> r.type == typ, eachrow(results)))

  println(io, "\\begin{tabular*}{\\textwidth}{@{}l@{\\extracolsep{\\fill}}cc@{}}")
  println(io, "  \\toprule")
  println(io, "  \\multicolumn{3}{@{}l}{\\textbf{Panel A. Estimation sample}} \\\\")
  println(io, "  \\midrule")
  for typ in [:sample_window, :module, :county, :time, :obs]
    n = row_of(typ).n
    n_str = n isa AbstractString ? n : _fmt_count(Int(n))
    println(io, "  " * labels[typ] * " & \\multicolumn{2}{r@{}}{$n_str} \\\\")
  end

  println(io, "  \\addlinespace[0.5em]")
  println(
    io,
    "  \\multicolumn{3}{@{}l}{\\textbf{Panel B. Reduced form estimates}} \\\\",
  )
  println(io, "  \\midrule")
  println(io, "  Outcome & Estimate & Std. error \\\\")
  println(io, "  \\cmidrule(r){1-1} \\cmidrule(){2-3}")
  for typ in [:p, :exp, :q]
    row = row_of(typ)
    # \phantom{-} lines positive estimates up with negative ones
    est = (row.coef >= 0 ? "\\phantom{-}" : "") * _fmt2dp(row.coef)
    println(io, "  " * labels[typ] * " & $est & $(_fmt2dp(row.se)) \\\\")
  end

  println(io, "  \\bottomrule")
  println(io, "\\end{tabular*}")
end

# ── retail_rfcoeff ────────────────────────────────────────────────────────────

function retail_rfcoeff(
  l::Int = 2,
  drop::Symbol = :onlyq,
  cluster::Union{Nothing,Symbol} = :module_by_county;
  rfmethod::Symbol = :raw,
)
  data = retail_data()
  to_drop = _get_retail_drop(drop, l)
  rfcoeff = ReducedFormCoeff(data, l; drop = to_drop, method = rfmethod)
  rfcov = ReducedFormCov(
    data,
    l;
    drop = to_drop,
    cluster = cluster,
    method = rfmethod,
  )
  covmat = rfcov.covmat
  ks, js, _ = _rf_pairs(l; drop = to_drop)

  coef_vals = rfcoeff.coeffs
  se_vals = sqrt.(diag(covmat))

  return DataFrame(; j = js, k = ks, coef = coef_vals, se = se_vals)
end
export retail_rfcoeff

function _retail_rfcoeff_table_meta()
  (
    _paper_table_meta()...,
    caption = "Reduced form moments used for limited information estimation",
    label = "tab:appendix_rfmoments_sales_tax",
    notes = join(
      [
        "The coefficients \$\\rho_{j,k,n}\$ are estimates of \$\\rho_{j,k}\$, the reduced form moments matched by the limited information estimator.",
        "Panel A reports the first-order moments used in the baseline specification.",
        "Panel B reports the additional higher-order moments used when the information set is expanded to \$(j+k \\leq 2)\$.",
      ],
      "\n",
    ),
  )
end

# Table SA.4
function _retail_rfcoeff_table(results::DataFrame, io::IO)
  _ref_sort(df) = df[sortperm(collect(zip(df.j .+ df.k, -df.j))), :]
  panel_a = _ref_sort(filter(r -> r.j + r.k == 1, results))
  panel_b = _ref_sort(filter(r -> r.j + r.k > 1, results))
  max_order = maximum(results.j .+ results.k)

  function print_panel(title, rows)
    println(io, "  \\multicolumn{5}{@{}l}{\\textit{$title}} \\\\")
    println(io, "  \\addlinespace[0.2em]")
    for row in eachrow(rows)
      ord = row.j + row.k
      println(
        io,
        "  $ord & $(row.j) & $(row.k) & $(_fmt2dp(row.coef)) & $(_fmt2dp(row.se)) \\\\",
      )
    end
  end

  println(io, "\\begin{tabular*}{\\textwidth}{@{\\extracolsep{\\fill}}ccccc@{}}")
  println(io, "  \\toprule")
  println(io, "  Order & \$j\$ & \$k\$ & \$\\rho_{j,k,n}\$ & SE \\\\")
  println(io, "  \\midrule")
  print_panel("Panel A. Baseline moments \$(j+k \\leq 1)\$", panel_a)
  println(io, "  \\midrule")
  print_panel(
    "Panel B. Additional moments \$(j+k \\leq $max_order)\$",
    panel_b,
  )
  println(io, "  \\bottomrule")
  println(io, "\\end{tabular*}")
end

# ── tsls ──────────────────────────────────────────────────────────────────────

function _tsls_side(df::DataFrame, side::Symbol; cluster::Union{Symbol,Nothing})
  endog = side === :d ? :p : :exp
  vc = cluster === nothing ? Vcov.robust() : Vcov.cluster(cluster)

  res = reg(
    df,
    FormulaTerm(term(:q), (ConstantTerm(1), term(endog) ~ term(:z))),
    vc,
  )
  β, se = coef(res)[end], stderror(res)[end]
  return (; β, se)
end

function _welfare_se(
  data::Data,
  r::Real,
  bdp_tsls::Real,
  bsp_tsls::Real,
  se_bdp_tsls::Real,
  se_bsp_tsls::Real,
  cluster::Union{Symbol,Nothing},
  rtol::Real,
)
  rf = ReducedFormCoeff(data, 1)
  rfcov = ReducedFormCov(data, 1; cluster = cluster)
  # π_p = ρ_{1,0}, π_q = ρ_{0,1} (switching to notation used in Zoutman et al.)
  πp, πq = rf.coeffs[1], rf.coeffs[2]
  Vπ = rfcov.covmat

  bdp = -πq / πp
  bsp = πq / (πp - 1)

  @info "Slopes: delta method vs 2SLS" bdp bdp_tsls bsp bsp_tsls
  isapprox(bdp, bdp_tsls; rtol = rtol) ||
    error("bdp point estimate mismatch: delta=$bdp, tsls=$bdp_tsls")
  isapprox(bsp, bsp_tsls; rtol = rtol) ||
    error("bsp point estimate mismatch: delta=$bsp, tsls=$bsp_tsls")

  # Jacobian J[i,j] = ∂(bdp,bsp)/∂π_j for j \in [p,q]
  J = [
    πq/πp^2 -1/πp
    -πq/(πp-1)^2 1/(πp-1)
  ]
  Vb = J * Vπ * J'

  se_bdp = sqrt(Vb[1, 1])
  se_bsp = sqrt(Vb[2, 2])
  @info "Slope SEs: delta method vs 2SLS" se_bdp se_bdp_tsls se_bsp se_bsp_tsls
  isapprox(se_bdp, se_bdp_tsls; rtol = rtol) ||
    error("SE_bdp mismatch: delta=$se_bdp, tsls=$se_bdp_tsls")
  isapprox(se_bsp, se_bsp_tsls; rtol = rtol) ||
    error("SE_bsp mismatch: delta=$se_bsp, tsls=$se_bsp_tsls")

  ∇mdwl =
    [r * (1 + r) * bsp^2; r * bdp^2] ./ (bdp + bsp + r * (1 - bdp) * bsp)^2
  ∇micd = [-(1 + r) * bsp; (1 + r) * bdp] ./ (bdp + (1 + r) * bsp)^2

  se_mdwl = sqrt(∇mdwl' * Vb * ∇mdwl)
  se_micd = sqrt(∇micd' * Vb * ∇micd)
  return (; micd = se_micd, mdwl = se_mdwl)
end

function tsls(;
  cluster::Union{Symbol,Nothing} = :module_by_county,
  r::Real = 0.072,
  rtol::Real = 1e-7,
)
  data = retail_data()
  df = data.df

  d = _tsls_side(df, :d; cluster)
  s = _tsls_side(df, :s; cluster)
  welfare_se = _welfare_se(data, r, -d.β, s.β, d.se, s.se, cluster, rtol)

  return DataFrame([
    (type = :bdp, coef = -d.β, se = d.se),
    (type = :bsp, coef = s.β, se = s.se),
    (type = :micd, coef = _micd(-d.β, s.β, r), se = welfare_se.micd),
    (type = :mdwl, coef = _mdwl(-d.β, s.β, r), se = welfare_se.mdwl),
  ])
end
export tsls
