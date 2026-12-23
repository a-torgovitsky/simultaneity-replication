struct ConditionalProbability{T<:Real}
  supp::Data
  pr::Vector{T}
end
export ConditionalProbability

nsupp(copr::ConditionalProbability) = length(copr.pr)

"""
    ConditionalProbability(data::Data; pr=nothing, tol=1e-12)

Construct a conditional probability distribution over rows of `data.df`.

Rules
-----
1. If `data.df` has duplicate rows:
   - Collapse to unique rows.
   - Probabilities = counts / group-sum.
   - **Error** if user also supplies `pr`.
2. If no duplicates:
   - If `pr === nothing`, probabilities = uniform within each group.
   - If `pr` is given, it must already be valid probabilities: each group's `pr` sums to 1 (within `tol`).
"""
function ConditionalProbability(
  data::Data;
  pr::Union{Nothing,AbstractVector{<:Real}} = nothing,
  tol::Real = 1e-12,
)
  all_cols = vcat([data.p, data.q], zcols(data), xcols(data))
  dedup_df = unique(data.df[:, all_cols])
  has_dupes = nrow(dedup_df) < nrow(data.df)

  if has_dupes
    if pr !== nothing
      throw(ArgumentError("Data has duplicates, cannot supply `pr`."))
    end
    # collapse to unique rows with counts
    supp_df = combine(groupby(data.df, all_cols), nrow => :count)
    data_cols = select(supp_df, Not(:count))
    supp = Data(
      data_cols;
      p = data.p,
      q = data.q,
      zsel = data.zsel,
      xsel = data.xsel,
    )
    pr_vec = Float64.(supp_df.count)
    # normalize by group
    groups = _group_rows_by_zx(supp)
    _normalize_by_group!(pr_vec, groups; tol)
  else
    supp = data
    if pr === nothing
      # uniform within each group
      groups = _group_rows_by_zx(supp)
      pr_vec = zeros(Float64, nrow(supp.df))
      for idxs in groups
        u = 1.0 / length(idxs)
        @inbounds for i in idxs
          pr_vec[i] = u
        end
      end
    else
      pr_vec = collect(pr)
      n = nrow(supp.df)
      @assert length(pr_vec) == n "length(pr)=$(length(pr_vec)) must equal nrow(supp)=$n."
      @assert all(!isnan, pr_vec) "pr contains NaNs."
      @assert all(x -> x >= -tol, pr_vec) "pr contains negatives below -tol."
      groups = _group_rows_by_zx(supp)
      _assert_group_sums_one(pr_vec, groups; tol)
    end
  end

  T = promote_type(eltype(pr_vec), Float64)
  return ConditionalProbability{T}(supp, convert(Vector{T}, pr_vec))
end

function _group_rows_by_zx(data)::Vector{Vector{Int}}
  gcols = vcat(zcols(data), xcols(data))
  if isempty(gcols)
    return [collect(axes(data.df, 1))]
  end
  gdf = groupby(data.df, gcols; sort = false)
  return [parentindices(sdf)[1] for sdf in gdf]
end

function _normalize_by_group!(
  pr::AbstractVector{<:Real},
  groups::Vector{Vector{Int}};
  tol = 1e-12,
)
  for idxs in groups
    s = sum(pr[i] for i in idxs)
    @assert s > tol "Group sum $s ≤ tol; cannot normalize."
    for i in idxs
      pr[i] = pr[i] / s
    end
  end
  return pr
end

function _assert_group_sums_one(
  pr::AbstractVector{<:Real},
  groups::Vector{Vector{Int}};
  tol = 1e-9,
)
  for (g, idxs) in enumerate(groups)
    s = sum(pr[i] for i in idxs)
    @assert isapprox(s, 1; atol = tol, rtol = 0) "Group $g sums to $s, not 1."
  end
  return nothing
end

# ————————————————————————————————————————————————————————————————
# Conditional CDF
# ————————————————————————————————————————————————————————————————

struct ConditionalCDF{T<:Real}
  supp::Data
  pr::Vector{T}
end
export ConditionalCDF

nsupp(ccdf::ConditionalCDF) = length(ccdf.pr)

"""
    ConditionalCDF(data::Data; pr=nothing, tol=1e-12, ny=nothing, nz=nothing)

Construct a conditional **bivariate CDF** over rows of `data.df`, i.e.
`P(P ≤ p, Q ≤ q | Z = z, X = x)` evaluated at the support rows.

Rules
-----
1. If `data.df` has duplicate rows:
   - Collapse to unique rows and keep counts.
   - Compute the groupwise CDF from counts.
   - **Error** if user also supplies `pr`.
2. If no duplicates:
   - If `pr === nothing`, treat each row as count 1 and compute CDF directly.
   - If `pr` is given, it must already be a valid conditional CDF per group.
3. If `ny` and `nz` are given, evaluate the CDF on a grid of `ny` quantiles each
   of P and Q, crossed with up to `nz` values of each instrument, instead of at
   the rows of `data`.
"""
function ConditionalCDF(
  data::Data;
  pr::Union{Nothing,AbstractVector{<:Real}} = nothing,
  tol::Real = 1e-12,
  ny::Union{Nothing,Int} = nothing,
  nz::Union{Nothing,Int} = nothing,
)

  if (ny !== nothing || nz !== nothing) && pr !== nothing
    throw(
      ArgumentError("`ny` and `nz` can only be used when `pr === nothing`."),
    )
  end
  ny !== nothing &&
    ny <= 0 &&
    throw(ArgumentError("`ny` must be a positive integer or `nothing`."))
  nz !== nothing &&
    nz <= 0 &&
    throw(ArgumentError("`nz` must be a positive integer or `nothing`."))
  if xor(ny === nothing, nz === nothing)
    throw(ArgumentError("Either provide both `ny` and `nz`, or neither."))
  end

  all_cols = vcat([data.p, data.q], zcols(data), xcols(data))
  dedup_df = unique(data.df[:, all_cols])
  has_dupes = nrow(dedup_df) < nrow(data.df)

  if has_dupes
    pr !== nothing &&
      throw(ArgumentError("Data has duplicates, cannot supply `pr`."))
    # collapse to unique rows with counts
    supp_df = combine(groupby(data.df, all_cols), nrow => :count)
    data_cols = select(supp_df, Not(:count))
    supp = Data(
      data_cols;
      p = data.p,
      q = data.q,
      zsel = data.zsel,
      xsel = data.xsel,
    )

    counts = Float64.(supp_df.count)
  else
    supp = data
    if pr === nothing
      counts = ones(Float64, nrow(supp.df))
    else
      # User provided a CDF directly; ny/nz must be nothing (checked above).
      cdf = collect(pr)
      n = nrow(supp.df)
      @assert length(cdf) == n "length(pr)=$(length(cdf)) must equal nrow(supp)=$n."
      @assert all(!isnan, cdf) "pr contains NaNs."

      T = promote_type(eltype(cdf), Float64)
      return ConditionalCDF{T}(supp, convert(Vector{T}, cdf))
    end
  end

  groups = _group_rows_by_zx(supp)

  if ny === nothing && nz === nothing
    # evaluate CDF at each row in Data
    cdf = zeros(Float64, length(counts))
    _counts_to_cdf!(cdf, counts, supp, groups; tol = tol)
  else
    grid = _grid_data(data, ny; nz = nz)
    cdf = zeros(Float64, nrow(grid.df))
    _counts_to_cdf!(cdf, counts, supp, groups, grid; tol = tol)
    supp = grid
  end

  T = promote_type(eltype(cdf), Float64)
  return ConditionalCDF{T}(supp, convert(Vector{T}, cdf))
end

# counts -> CDF within each (Z,X)
# For each row i in a group, CDF(i) = (sum of counts over rows (p',q') ≤ (p_i,q_i)) / group_total.
function _counts_to_cdf!(
  out::AbstractVector{<:Real},
  counts::AbstractVector{<:Real},
  data::Data,
  groups::Vector{Vector{Int}};
  tol::Real = 1e-12,
)
  pcol, qcol = data.p, data.q
  @inbounds for idxs in groups
    total = sum(counts[j] for j in idxs)
    @assert total > tol "Group total $total ≤ tol; cannot form CDF."
    pvals = data.df[idxs, pcol]
    qvals = data.df[idxs, qcol]
    for (k, i) in enumerate(idxs)
      pk = pvals[k]
      qk = qvals[k]
      s = zero(eltype(out))
      for (ℓ, j) in enumerate(idxs)
        if pvals[ℓ] <= pk && qvals[ℓ] <= qk
          s += counts[j]
        end
      end
      out[i] = s / total
    end
  end
  return out
end

# Evaluate Pr(P ≤ p, Q ≤ q | Z = z, X = x) on a *grid* Data.
#
# - `data`  : support Data where counts live
# - `groups`: indices of rows in `data`, grouped by (Z,X) via `_group_rows_by_zx`.
# - `grid`  : Data whose rows are (P,Q,Z,X) points where we want to evaluate CDF.
function _counts_to_cdf!(
  out::AbstractVector{<:Real},
  counts::AbstractVector{<:Real},
  data::Data,
  groups::Vector{Vector{Int}},
  grid::Data;
  tol::Real = 1e-12,
)
  @assert length(out) == nrow(grid.df)

  pvals = p(data)
  qvals = q(data)
  # All Z and X column names
  zxnames = vcat(zcols(data), xcols(data))
  G = length(groups)

  # Precompute:
  #   - total mass per group (denominator for conditional CDF),
  #   - a Dict from each (Z,X) value -> group index.
  group_totals = Vector{Float64}(undef, G)
  key_to_group = Dict{Tuple,Int}()

  @inbounds for (g, idxs) in enumerate(groups)
    first_idx = idxs[1]
    row = data.df[first_idx, zxnames]
    gkey = Tuple(row) # (z1, z2, x1, ...) tuple

    key_to_group[gkey] = g
    total = sum(counts[j] for j in idxs)
    @assert total > tol "Group total $total ≤ tol; cannot form conditional CDF."
    group_totals[g] = total
  end

  @inbounds for i = 1:nrow(grid.df)
    # Look up which (Z,X) group this grid row belongs to
    grow = grid.df[i, zxnames]
    gkey = Tuple(grow)
    g = get(key_to_group, gkey, 0)
    g == 0 && error(
      "Grid point at row $i has (Z,X) = $(gkey) not present in the data groups.",
    )
    idxs = groups[g]
    total = group_totals[g]

    # P,Q at this grid point
    Pi = p(grid)[i]
    Qi = q(grid)[i]
    s = 0.0
    for j in idxs
      if pvals[j] <= Pi && qvals[j] <= Qi
        s += counts[j]
      end
    end
    out[i] = s / total
  end

  return out
end
