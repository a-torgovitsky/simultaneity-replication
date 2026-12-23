# Notation as in the paper: j is the power of P, k the power of Q, and l the
# maximum of j + k
struct ReducedFormCoeff
  l::Int
  coeffs::Vector{<:Real}
end
export ReducedFormCoeff

# Estimators of ρ_{j,k} from data:
#   :residual  powers of the first-order residuals, as in Beran and Hall (1992)
#   :raw       powers of the raw outcomes (default; the estimator in the paper)
# Both are consistent and they agree at order one. At higher orders the
# raw-power estimate is the residual-power estimate plus an estimate of zero
# (see `_rf_moments`).
const RF_METHODS = (:raw, :residual)

function ReducedFormCoeff(
  data::Data,
  l::Int;
  drop::Union{Nothing,Tuple{Int,Int},AbstractVector{<:Tuple{Int,Int}}} = nothing,
  method::Symbol = :raw,
)
  @assert l > 0 "l must be positive"
  @assert method in RF_METHODS "method must be one of $(RF_METHODS) (got $(repr(method)))"

  P = p(data)
  Q = q(data)
  Zdf = Z(data)
  @assert size(Zdf, 2) == 1 "ReducedFormCoeff(data, l) supports exactly one instrument"
  Zvec = Zdf[!, 1]

  coeffs = if method === :raw
    _rfcoeffs_est(P, Q, Zvec, l; drop = drop)
  else
    first(_rf_moments(P, Q, Zvec, l; drop = drop, method = method))
  end
  return ReducedFormCoeff(l, coeffs)
end

# Raw powers: compute all empirical reduced-form coefficients ρ_{j,k}
# up to some max j+k using OLS regressions y = P^j * Q^k on 1, Z, Z^2, ...,
# Z^{j+k}, and extracting the coefficient on Z^{j+k}.
function _rfcoeffs_est(
  P::AbstractVector{<:Real},
  Q::AbstractVector{<:Real},
  Z::AbstractVector{<:Real},
  l::Int;
  drop::Union{Nothing,Tuple{Int,Int},AbstractVector{<:Tuple{Int,Int}}} = nothing,
)
  n = length(P)

  ks, js, jks = _rf_pairs(l; drop = drop)
  @assert !isempty(jks) "After applying drop, there are no remaining (j,k) equations to estimate."
  l_eff = maximum(jks)

  # Precompute Z^1, ..., Z^l_eff as an nxl_eff matrix
  Zpow = hcat((Z .^ power for power = 1:l_eff)...)

  # add intercept
  Zdesign = hcat(ones(eltype(Z), n), Zpow)

  coeffs = Vector{Float64}(undef, length(jks))

  for t in eachindex(jks)
    k = ks[t]
    j = js[t]
    jk = jks[t]

    # LHS: P^j * Q^k
    y = (P .^ j) .* (Q .^ k)

    # Design matrix: intercept + Z^1, ..., Z^jk
    X = @view Zdesign[:, 1:(jk+1)]

    β = X \ y
    coeffs[t] = β[end]  # coefficient on Z^jk
  end

  return coeffs
end

# normalize / validate drop list
function _rf_drop_set(
  l::Int,
  drop::Union{Nothing,Tuple{Int,Int},AbstractVector{<:Tuple{Int,Int}}},
)
  drop === nothing && return Set{Tuple{Int,Int}}()

  drops = drop isa Tuple{Int,Int} ? (drop,) : drop
  out = Set{Tuple{Int,Int}}()

  for (jdrop, kdrop) in drops
    @assert jdrop ≥ 0 && kdrop ≥ 0 "drop must contain (j,k) tuples with j,k ≥ 0"
    @assert jdrop + kdrop > 0 "drop cannot contain (0,0)"
    @assert jdrop + kdrop ≤ l "each drop=(j,k) must satisfy j+k ≤ l (got $(jdrop+kdrop) > $l)"
    push!(out, (jdrop, kdrop))
  end

  return out
end

# ordering helper to match ReducedFormCoeff loop order
function _rf_pairs(
  l::Int;
  drop::Union{Nothing,Tuple{Int,Int},AbstractVector{<:Tuple{Int,Int}}} = nothing,
)
  @assert l > 0

  drop_set = _rf_drop_set(l, drop)
  ncoeffs_total = (l + 1) * (l + 2) ÷ 2 - 1
  ncoeffs_keep = ncoeffs_total - length(drop_set)

  ks = Vector{Int}(undef, ncoeffs_keep)
  js = Vector{Int}(undef, ncoeffs_keep)
  jks = Vector{Int}(undef, ncoeffs_keep)

  t = 0
  for k = 0:l
    for j = 0:(l-k)
      jk = j + k
      if jk > 0
        (j, k) in drop_set && continue
        t += 1
        ks[t] = k
        js[t] = j
        jks[t] = jk
      end
    end
  end
  return ks, js, jks
end

# build regression formula using FixedEffectModels:
# y ~ eq + \sum_{ℓ=1..l_eff} [ eq & zℓ ]
function _rf_stacked_formula(
  l::Int;
  drop::Union{Nothing,Tuple{Int,Int},AbstractVector{<:Tuple{Int,Int}}} = nothing,
)
  _, _, jks = _rf_pairs(l; drop = drop)
  @assert !isempty(jks) "After applying drop, there are no remaining (j,k) equations to estimate."
  l_eff = maximum(jks)

  lhs = term(:y)

  use_eq = length(jks) > 1
  if !use_eq
    # Single-equation case: no categorical eq term (avoids contrasts)
    rhs = ConstantTerm(1)
    for ℓ = 1:l_eff
      rhs = rhs + term(Symbol(:z, ℓ))
    end
    return lhs ~ rhs
  end

  # Multi-equation stacked case
  rhs = ConstantTerm(0) + term(:eq)
  for ℓ = 1:l_eff
    rhs = rhs + (term(:eq) & term(Symbol(:z, ℓ)))
  end
  return lhs ~ rhs
end

# Produces stacked DF with columns: y, eq, z1..zl_eff, and optional cluster column.
# Varying-regressor restriction enforced via masking: in equation m with jk =
# j + k, set zℓ=0 for ℓ>jk
function _rf_stacked_df(
  data::Data,
  l::Int;
  cluster::Union{Symbol,Nothing} = nothing,
  drop::Union{Nothing,Tuple{Int,Int},AbstractVector{<:Tuple{Int,Int}}} = nothing,
)
  P, Q, Zdf = p(data), q(data), Z(data)
  @assert size(Zdf, 2) == 1 "_rf_stacked_df supports exactly one instrument"
  Zvec = Zdf[!, 1]

  n = length(P)
  @assert length(Q) == n
  @assert length(Zvec) == n

  ks, js, jks = _rf_pairs(l; drop = drop)
  @assert !isempty(jks) "After applying drop, there are no remaining (j,k) equations to stack."
  l_eff = maximum(jks)

  # Base DF from underlying data vectors, with Z^1..Z^l_eff columns
  base =
    DataFrame(; P = P, Q = Q, (Symbol(:z, ℓ) => (Zvec .^ ℓ) for ℓ = 1:l_eff)...)

  # add clustering column
  if cluster !== nothing
    if cluster === :id
      if hasproperty(data.df, :id)
        @warn(
          "data.df already has an :id column; " *
          "overwriting it in the stacked df for individual-level clustering."
        )
      end
      base.id = collect(1:n)
    else
      base[!, cluster] = data.df[!, cluster]
    end
  end

  blocks = Vector{DataFrame}(undef, length(jks))

  for t in eachindex(jks)
    k = ks[t]
    j = js[t]
    jk = jks[t]

    zpairs = (
      Symbol(:z, ℓ) => (ℓ <= jk ? base[!, Symbol(:z, ℓ)] : 0.0) for ℓ = 1:l_eff
    )

    blocks[t] = DataFrame(;
      eq = fill("($j, $k)", n),
      y = (P .^ j) .* (Q .^ k),
      (cluster === nothing ? () : (cluster => base[!, cluster],))...,
      zpairs...,
    )
  end

  return vcat(blocks...; cols = :setequal)
end

# identify coefficient indices for rho:
# rho_m is the coefficient on eq: (j(m), k(m)) & z_{j(m)+k(m)}
function _rf_coef_indices(
  res::FixedEffectModel,
  l::Int;
  drop::Union{Nothing,Tuple{Int,Int},AbstractVector{<:Tuple{Int,Int}}} = nothing,
)
  ks, js, jks = _rf_pairs(l; drop = drop)
  @assert !isempty(jks) "After applying drop, there are no remaining (j,k) equations."

  cn = String.(coefnames(res))
  name_to_idx = Dict{String,Int}(nm => idx for (idx, nm) in enumerate(cn))
  use_eq = length(jks) > 1
  idxs = Vector{Int}(undef, length(jks))

  for t in eachindex(jks)
    j = js[t]
    k = ks[t]
    jk = jks[t]

    key = use_eq ? "eq: ($(j), $(k)) & z$(jk)" : "z$(jk)"
    idx = get(name_to_idx, key, 0)

    @assert idx != 0 "Could not find coefficient name `$key` in coefnames(res)."
    idxs[t] = idx
  end

  return idxs
end

struct ReducedFormCov
  l::Int
  covmat::Matrix{Float64}
end
export ReducedFormCov

function ReducedFormCov(
  data::Data,
  l::Int;
  cluster::Union{Symbol,Nothing} = :id,
  drop::Union{Nothing,Tuple{Int,Int},AbstractVector{<:Tuple{Int,Int}}} = nothing,
  method::Symbol = :raw,
)
  @assert l > 0 "l must be positive"
  @assert method in RF_METHODS "method must be one of $(RF_METHODS) (got $(repr(method)))"

  # Residual powers: sandwich covariance from the influence contributions of
  # `_rf_moments`.
  if method === :residual
    P, Q, Zdf = p(data), q(data), Z(data)
    @assert size(Zdf, 2) == 1 "ReducedFormCov supports exactly one instrument"
    _, psi = _rf_moments(P, Q, Zdf[!, 1], l; drop = drop, method = method)
    covmat = if cluster === nothing || cluster === :id
      # each observation is its own cluster
      _rf_cluster_cov(psi)
    else
      _rf_cluster_cov(psi, data.df[!, cluster])
    end
    return ReducedFormCov(l, covmat)
  end

  # Raw powers: the stacked regression.
  # Determine whether we have >1 equation (only then do we need eq contrasts)
  _, _, jks = _rf_pairs(l; drop = drop)
  @assert !isempty(jks) "After applying drop, there are no remaining (j,k) equations."
  use_eq = length(jks) > 1

  sdf = _rf_stacked_df(data, l; cluster = cluster, drop = drop)

  f = _rf_stacked_formula(l; drop = drop)

  vc = cluster === nothing ? Vcov.robust() : Vcov.cluster(cluster)
  kw = use_eq ? (; contrasts = Dict(:eq => DummyCoding())) : NamedTuple()
  res = reg(sdf, f, vc; kw...)

  V = vcov(res)
  idxs = _rf_coef_indices(res, l; drop = drop)
  covmat = V[idxs, idxs]
  return ReducedFormCov(l, covmat)
end

# ── Moments and their influence contributions ─────────────────────────────────

# Integer id (1, ..., G) of each row's cluster, and G.
function _rf_group_ids(v::AbstractVector)
  ids = Vector{Int}(undef, length(v))
  seen = Dict{eltype(v),Int}()
  for (i, x) in pairs(v)
    ids[i] = get!(seen, x, length(seen) + 1)
  end
  return ids, length(seen)
end

# Replace each column of M by its residual from a regression on
# (1, z, ..., z^deg).
function _rf_partial_out!(M::Matrix{Float64}, z::Vector{Float64}, deg::Int)
  V = [z[i]^r for i in eachindex(z), r = 0:deg]
  M .= M - V * (qr(V, ColumnNorm()) \ M)
  return M
end

# Slope of each outcome on Z^jk after (1, Z, ..., Z^{jk-1}) has been partialled
# out of both. `orders[t]` is the jk of `ys[t]`.
# `zs` is Z in standard deviation units and `s` is that standard deviation.
#
# Returns the slopes in the units of Z, psi (psi[i, t] is the contribution of
# observation i to slope t) and, if `residuals`, the residuals of the simple
# regressions (otherwise `nothing`).
function _rf_slopes(
  zs::Vector{Float64},
  s::Real,
  orders::AbstractVector{Int},
  ys::AbstractVector{<:AbstractVector{<:Real}};
  residuals::Bool = false,
)
  n = length(zs)
  coeffs = Vector{Float64}(undef, length(orders))
  psi = Matrix{Float64}(undef, n, length(orders))
  res = residuals ? Matrix{Float64}(undef, n, length(orders)) : nothing

  for jk in unique(orders)
    eqs = findall(==(jk), orders)

    # first column: Z^jk; then the outcome of each equation of this order
    M = Matrix{Float64}(undef, n, 1 + length(eqs))
    M[:, 1] = zs .^ jk
    for (m, t) in enumerate(eqs)
      M[:, 1+m] = ys[t]
    end
    total = sum(abs2, M[:, 1])

    _rf_partial_out!(M, zs, jk - 1)

    x = M[:, 1]
    sxx = dot(x, x)
    @assert sxx > 1e-10 * total "Z^$jk has no variation left: Z needs more than $jk values."

    for (m, t) in enumerate(eqs)
      y = @view M[:, 1+m]
      b = dot(x, y) / sxx
      e = y .- b .* x
      coeffs[t] = b / s^jk
      psi[:, t] = x .* e ./ (sxx * s^jk)
      residuals && (res[:, t] = e)
    end
  end

  return coeffs, psi, res
end

# Central moments that the kept (j,k) need: every (s,t) ≠ (0,0) with s ≤ j and
# t ≤ k for some kept (j,k), in the loop order of _rf_pairs.
function _rf_central_pairs(js::AbstractVector{Int}, ks::AbstractVector{Int})
  need = Set{Tuple{Int,Int}}()
  for (j, k) in zip(js, ks), s = 0:j, t = 0:k
    s + t > 0 && push!(need, (s, t))
  end

  l_eff = maximum(js .+ ks)
  cjs = Int[]
  cks = Int[]
  for t = 0:l_eff, s = 0:(l_eff-t)
    (s, t) in need || continue
    push!(cjs, s)
    push!(cks, t)
  end
  return cjs, cks
end

# Row m holds the weights that ρ_{js[m],ks[m]} puts on the central moments
# listed in (cjs, cks): binom(j,s) binom(k,t) bP^{j-s} bQ^{k-t}.
function _rf_residual_weights(js, ks, cjs, cks, bP::Real, bQ::Real)
  W = zeros(length(js), length(cjs))
  for (m, (j, k)) in enumerate(zip(js, ks))
    for (c, (s, t)) in enumerate(zip(cjs, cks))
      (s <= j && t <= k) || continue
      W[m, c] = binomial(j, s) * binomial(k, t) * bP^(j - s) * bQ^(k - t)
    end
  end
  return W
end

# Estimates of ρ_{j,k} and each observation's influence on them.
#
# Every regression here is of an outcome on Z^jk with (1, Z, ..., Z^{jk-1})
# partialled out of both (`_rf_slopes`).
#
# :raw. The outcome for ρ_{j,k} is P^j Q^k and jk = j + k. This reproduces
# `_rfcoeffs_est`.
#
# :residual. Let bP, bQ be the order-one slopes of P and Q, and UP, UQ the
# residuals of those two regressions. The (s,t) central moment μ_{s,t} of the
# reduced form coefficients on Z is the slope with outcome UP^s UQ^t and
# jk = s + t, and
#   ρ_{j,k} = Σ_{s ≤ j, t ≤ k} binom(j,s) binom(k,t) bP^{j-s} bQ^{k-t} μ_{s,t},
# with μ_{0,0} = 1 and μ_{1,0} = μ_{0,1} = 0. For example ρ_{2,0} = bP^2 + μ_{2,0}
# and ρ_{1,1} = bP * bQ + μ_{1,1}. The raw-power regression does not use the
# fact that E[P | Z] and E[Q | Z] are linear in Z: at order two its estimate
# equals this one plus terms such as 2 * bP * (slope with outcome Z * UP and
# jk = 2), which estimate zero.
#
# Returns (coeffs, psi) in the order of `_rf_pairs`. psi[i, t] is the
# contribution of observation i to coefficient t, so that sums of psi over
# clusters give the sandwich covariance (`_rf_cluster_cov`). For :residual,
# psi is the psi of the order-one and central-moment regressions times the
# weights above. The weights are not differentiated in (bP, bQ): that term
# cancels against the effect of estimating the residuals.
function _rf_moments(
  P::AbstractVector{<:Real},
  Q::AbstractVector{<:Real},
  Z::AbstractVector{<:Real},
  l::Int;
  drop::Union{Nothing,Tuple{Int,Int},AbstractVector{<:Tuple{Int,Int}}} = nothing,
  method::Symbol = :raw,
)
  @assert method in RF_METHODS "method must be one of $(RF_METHODS) (got $(repr(method)))"

  n = length(P)
  ks, js, jks = _rf_pairs(l; drop = drop)
  @assert !isempty(jks) "After applying drop, there are no remaining (j,k) equations to estimate."

  # Z in standard deviation units, so that its powers stay well scaled
  s = std(Z)
  @assert s > 0 "Z has no variation"
  zs = Float64.(Z) ./ s

  if method === :raw
    ys = [(P .^ j) .* (Q .^ k) for (j, k) in zip(js, ks)]
    coeffs, psi, _ = _rf_slopes(zs, s, jks, ys)
    return coeffs, psi
  end

  # order one: slopes, influence and residuals
  (bP, bQ), psi1, U = _rf_slopes(zs, s, [1, 1], [P, Q]; residuals = true)
  UP, UQ = U[:, 1], U[:, 2]

  # central moments; the order-one entries are zero, and their psi is that of
  # bP or bQ
  cjs, cks = _rf_central_pairs(js, ks)
  cjks = cjs .+ cks
  mu = zeros(length(cjs))
  phi = Matrix{Float64}(undef, n, length(cjs))
  for c in findall(==(1), cjks)
    phi[:, c] = psi1[:, cjs[c] == 1 ? 1 : 2]
  end
  high = findall(>(1), cjks)
  if !isempty(high)
    ys = [(UP .^ cjs[c]) .* (UQ .^ cks[c]) for c in high]
    mu[high], phi[:, high], _ = _rf_slopes(zs, s, cjks[high], ys)
  end

  W = _rf_residual_weights(js, ks, cjs, cks, bP, bQ)
  coeffs = [bP^j * bQ^k for (j, k) in zip(js, ks)] .+ W * mu
  return coeffs, phi * W'
end

# Cluster-robust covariance of the coefficients from their influence
# contributions. Without `cluster`, every observation is its own cluster.
function _rf_cluster_cov(
  psi::Matrix{Float64},
  cluster::Union{Nothing,AbstractVector} = nothing,
)
  if cluster === nothing
    S, G = psi, size(psi, 1)
  else
    ids, G = _rf_group_ids(cluster)
    S = zeros(G, size(psi, 2))
    for t in axes(psi, 2), i in axes(psi, 1)
      S[ids[i], t] += psi[i, t]
    end
  end
  return (G / (G - 1)) .* (S' * S)
end
