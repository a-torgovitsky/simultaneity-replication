# sanity check for breakpoint vectors (weakly increasing + no repeated endpoints)
function _check_breakpoints(bp::AbstractVector{<:Real})
  @assert length(bp) ≥ 2 "need at least two breakpoints"
  b = Float64.(bp)
  @assert all(diff(b) .>= 0) "breakpoints must be weakly increasing"
  # forbid repeated endpoints in input (the basis constructor will clamp to k 
  # copies itself, and we want to avoid degenerate bfuncs)
  @assert (length(b) == 1 || b[2] > b[1]) "left endpoint repeated in input"
  @assert (length(b) == 2 || b[end] > b[end-1]) "right endpoint repeated in input"
  return b
end

struct CubicMSpline <: Distributions.ContinuousUnivariateDistribution
  breakpoints::Vector{Float64}
  b::Int
  bs4::BSplines.BSpline{BSplines.BSplineBasis{Vector{Float64}}}
  basis5::BSplines.BSplineBasis{Vector{Float64}}
  a::Float64
  c::Float64
  function CubicMSpline(breakpoints::AbstractVector{<:Real}, b::Int)
    bp = collect(Float64, _check_breakpoints(breakpoints))
    basis4 = BSplines.BSplineBasis(4, bp)
    nbasis = length(basis4)
    @assert 1 ≤ b ≤ nbasis "basis index b out of range for cubic (1:$nbasis)"
    bs4 = basis4[b]
    a, c = BSplines.support(bs4)
    basis5 = BSplines.BSplineBasis(5, bp)
    new(bp, b, bs4, basis5, a, c)
  end
end
export CubicMSpline

Base.:(==)(f::CubicMSpline, g::CubicMSpline) =
  f.b == g.b && f.breakpoints == g.breakpoints

Base.hash(f::CubicMSpline, h::UInt) = hash((f.breakpoints, f.b), h)

# print as something like:
# CubicMSpline(knots = <knot vector>, b = <basis index>, support = [a, c])
Base.show(io::IO, d::CubicMSpline) = begin
  ioc = IOContext(io, :compact => true, :limit => true)
  kv = BSplines.knots(d.bs4.basis)
  print(ioc, "CubicMSpline(knots = ")
  show(ioc, kv)
  print(ioc, ", b = ", d.b, ", support = [", d.a, ", ", d.c, "])")
end

Base.show(io::IO, ::MIME"text/plain", d::CubicMSpline) = begin
  ioc = IOContext(io, :compact => true, :limit => true)
  kv = BSplines.knots(d.bs4.basis)
  print(ioc, "CubicMSpline(knots = ")
  show(ioc, kv)
  print(ioc, ", b = ", d.b, ", support = [", d.a, ", ", d.c, "])")
end

# rand via inverse CDF
Base.rand(rng::AbstractRNG, d::CubicMSpline) =
  Distributions.quantile(d, rand(rng))
Base.rand(d::CubicMSpline) = Distributions.quantile(d, rand())
Distributions.sampler(d::CubicMSpline) = d

function Distributions.pdf(d::CubicMSpline, x::Real)
  (x < d.a || x > d.c) && return 0.0
  B = d.bs4(x)
  return (4.0 / (d.c - d.a)) * B
end

function Distributions.logpdf(d::CubicMSpline, x::Real)
  p = Distributions.pdf(d, x)
  p == 0.0 && return -Inf
  return log(p)
end

# CDF via the I-spline identity (de Boor 2001)
function Distributions.cdf(d::CubicMSpline, x::Real)
  x ≤ d.a && return 0.0
  x ≥ d.c && return 1.0

  # evaluate only the 5 nonzero order-5 B-splines at x
  # (returns an OffsetArray keyed by global basis indices)
  vals = BSplines.bsplines(d.basis5, x)

  cut = d.b + 1
  F = 0.0
  @inbounds for i in eachindex(vals)
    if i ≥ cut
      F += vals[i]
    end
  end

  return F
end

function Distributions.quantile(d::CubicMSpline, p::Real)
  @assert 0.0 ≤ p ≤ 1.0 "p must be in [0,1]"
  p ≤ 0 && return d.a
  p ≥ 1 && return d.c

  # target equation: F(x)-p = 0 on (a,c)
  Fcdf(x) = Distributions.cdf(d, x) - p

  lo = nextfloat(d.a)
  hi = prevfloat(d.c)
  Flo = Fcdf(lo)
  Fhi = Fcdf(hi)
  @assert Flo ≤ 0.0 ≤ Fhi "target p=$p not bracketed: F(lo)=$(Flo+p), F(hi)=$(Fhi+p)"

  # Alefeld-Potra-Shi bracketing root finder
  x = Roots.find_zero(Fcdf, (lo, hi), Roots.A42())

  return x
end

Distributions.minimum(d::CubicMSpline) = d.a
Distributions.maximum(d::CubicMSpline) = d.c
Distributions.insupport(d::CubicMSpline, x::Real) = (d.a ≤ x ≤ d.c)

function _mk_mspline_vec_from_breakpoints(bp::AbstractVector)
  bps = _check_breakpoints(bp)
  basis4 = BSplines.BSplineBasis(4, bps)
  N = length(basis4)
  out = Vector{Distributions.UnivariateDistribution}(undef, N)
  @inbounds for b = 1:N
    bs4 = basis4[b]
    a, c = BSplines.support(bs4)
    @assert c > a "degenerate support at basis index b=$b, lo = $a, hi = $c"
    out[b] = CubicMSpline(bps, b)
  end
  return out
end

_as_marginals(x::AbstractVector{<:Real}) = _mk_mspline_vec_from_breakpoints(x)
_as_marginals(x::AbstractVector{<:Distributions.UnivariateDistribution}) = x

_as_shifter(x::AbstractVector) = _as_marginals(x)
_as_shifter(x::ZoutmanShifter) = x

const BSplineBasisArg = Union{AbstractVector{<:Real},Seq,ZoutmanShifter}

function _get_bspline_basis(
  pairs::Pair{Symbol,<:BSplineBasisArg}...;
  num_bdraws::Int,
)
  return SmoothBasis(
    (
      begin
        comp === :Z1 ? (comp => (side = "s", sub = _as_shifter(bp))) :
        (comp => _as_marginals(bp))
      end for (comp, bp) in pairs
    )...;
    num_bdraws = num_bdraws,
  )
end
export _get_bspline_basis

refine_once(bp::AbstractVector{<:Real}) = begin
  @assert issorted(bp) "breakpoints must be sorted before refinement"
  @assert length(bp) ≥ 2
  mids = @views (bp[1:end-1] .+ bp[2:end]) ./ 2
  newbp = unique!(sort!(vcat(bp, mids)))
  return newbp
end

# refinement matrix helpers

"""
    _refine_coeffs_matrix_1d(coarse_bp::AbstractVector{<:Real},
                             fine_bp::AbstractVector{<:Real})::SparseMatrixCSC{Float64}

Let `f_1, ..., f_n` be the cubic B-spline basis associated with the coarse
breakpoints `coarse_bp`, and `g_1, ..., g_m` the cubic B-spline basis associated
with the refined breakpoints `fine_bp`, where the endpoints are the same and
only internal knots have been added.

This function returns the refinement matrix `S` of size (m x n) such that

    [f_1(x) ... f_n(x)] = [g_1(x) ... g_m(x)] * S

for all x, and therefore, for any coefficient vector `c_coarse`,

    c_fine = S * c_coarse

represents the *same* spline function on the refined basis. Errors if `fine_bp`
is not a pure refinement of `coarse_bp` (same endpoints, nondecreasing knot
multiplicities).
"""
function _refine_coeffs_matrix_1d(
  coarse_bp::AbstractVector{<:Real},
  fine_bp::AbstractVector{<:Real},
)
  @assert issorted(coarse_bp) && issorted(fine_bp)
  @assert first(coarse_bp) == first(fine_bp) && last(coarse_bp) == last(fine_bp) "endpoints must match"

  # Build knot vectors from breakpoints
  order = 4
  build_clamped_knots(bp) =
    vcat(fill(first(bp), order), bp[2:end-1], fill(last(bp), order))
  knots_c = build_clamped_knots(collect(Float64, coarse_bp))
  knots_f = build_clamped_knots(collect(Float64, fine_bp))

  # check that fine knot multiplicity ≥ coarse knot multiplicity at each knot
  let knot_counts = Dict{Float64,Tuple{Int,Int}}()
    for knot in knots_c
      coarse_count, fine_count = get(knot_counts, knot, (0, 0))
      knot_counts[knot] = (coarse_count + 1, fine_count)
    end
    for knot in knots_f
      coarse_count, fine_count = get(knot_counts, knot, (0, 0))
      knot_counts[knot] = (coarse_count, fine_count + 1)
    end
    for (knot, (coarse_mult, fine_mult)) in knot_counts
      @assert fine_mult ≥ coarse_mult "not a refinement at knot $knot"
    end
  end

  degree = order - 1
  num_bfuncs_c = length(knots_c) - order
  num_bfuncs_f = length(knots_f) - order
  @assert num_bfuncs_f ≥ num_bfuncs_c

  # Single-knot insertion (Boehm 1980)
  # update knot vector and coefficient map once
  function _insert_one_knot(knots::Vector{Float64}, knot_to_insert::Float64)
    # Find span index k with knots[k] ≤ knot_to_insert < knots[k+1]
    k = findlast(t -> t ≤ knot_to_insert, knots)
    @assert k !== nothing && k < length(knots) "knot_to_insert outside support"
    num_bfuncs_new = (length(knots) - order) + 1
    S_step = spzeros(Float64, num_bfuncs_new, num_bfuncs_new - 1)

    # Copy coefficients for B-splines entirely to the left of the new knot
    for i = 1:(k-degree)
      S_step[i, i] = 1.0
    end

    # convex combination of affected B-splines
    for i = (k-degree+1):k
      denom = knots[i+degree] - knots[i]
      α = denom == 0 ? 0.0 : (knot_to_insert - knots[i]) / denom
      @assert 0.0 ≤ α ≤ 1.0
      S_step[i, i-1] += (1 - α)
      S_step[i, i] += α
    end

    # Copy coefficients for B-splines to the right of the new knot (index shifted by 1)
    for i = (k+1):num_bfuncs_new
      S_step[i, i-1] = 1.0
    end

    updated_knots = vcat(knots[1:k], knot_to_insert, knots[(k+1):end])
    return S_step, updated_knots
  end

  # Compute extra knot multiplicities in fine basis vs coarse basis
  function _knot_mult_diff(knots_a, knots_b)
    counts_a = Dict{Float64,Int}()
    counts_b = Dict{Float64,Int}()

    for knot in knots_a
      counts_a[knot] = get(counts_a, knot, 0) + 1
    end
    for knot in knots_b
      counts_b[knot] = get(counts_b, knot, 0) + 1
    end

    extra_mult = Dict{Float64,Int}()
    for (knot, mult_b) in counts_b
      mult_a = get(counts_a, knot, 0)
      diff = mult_b - mult_a
      if diff > 0
        extra_mult[knot] = diff
      end
    end
    return extra_mult
  end

  knots_current = copy(knots_c)
  S_total = sparse(I, num_bfuncs_c, num_bfuncs_c)
  extra_mult = _knot_mult_diff(knots_c, knots_f)

  for knot in sort(collect(keys(extra_mult)))
    for _ = 1:extra_mult[knot]
      S_step, knots_current = _insert_one_knot(knots_current, knot)
      S_total = S_step * S_total
    end
  end

  @assert size(S_total, 1) == num_bfuncs_f && size(S_total, 2) == num_bfuncs_c
  @assert minimum(S_total.nzval; init = 0.0) ≥ -1e-14 "negative entries in refinement matrix"
  return dropzeros(S_total)
end


"""
    pushforward_pr(sp_coarse::SmoothModelParameter,
                   sb_fine::SmoothBasis)::Vector{Float64}

Let `sb_coarse = sp_coarse.sb` be a tensor-product M-spline basis with 1D
subbases for (B0d, B1d, B0s, B1s, Z1^d, Z1^s, ...), and let `sp_coarse.pr` be
probabilities over its tensor basis functions. Let `sb_fine` be a *refinement*
of `sb_coarse` obtained by adding internal knots to one or more 1D subbases.

For each 1D component, there exists a refinement matrix `W` such that
the normalized basis functions satisfy

    [f_1(x) ... f_n(x)] = [g_1(x) ... g_m(x)] * W,

and each column of `W` is a probability vector (nonnegative, sums to 1).

The tensor-product refinement map is the Kronecker product of these 1D
`W` matrices in the same subbasis order as `build_densvec`. This
function constructs that tensor map and returns

    pr_fine = W_tensor * sp_coarse.pr

so that the spline density represented by `(sb_fine, pr_fine)` is the *same* as the 
spline density represented by `sp_coarse`.
"""
function pushforward_pr(sp_coarse, sb_fine)
  sb_coarse = sp_coarse.sb
  pr_coarse = sp_coarse.pr
  @assert length(sb_coarse) == length(pr_coarse) "pr length must match coarse basisdim"

  # Subbasis list in the fixed order used by build_densvec:
  # [B0d, B1d, B0s, B1s, Z1^d, Z1^s, Z2^d, Z2^s, ...]
  subbases_c =
    Any[sb_coarse.d[1], sb_coarse.d[2], sb_coarse.s[1], sb_coarse.s[2]]
  subbases_f = Any[sb_fine.d[1], sb_fine.d[2], sb_fine.s[1], sb_fine.s[2]]
  num_Z_c = max(length(sb_coarse.d), length(sb_coarse.s)) - 2
  num_Z_f = max(length(sb_fine.d), length(sb_fine.s)) - 2
  @assert num_Z_c == num_Z_f "number of Z subbases changed"
  for k = 1:num_Z_c
    push!(subbases_c, sb_coarse.d[2+k], sb_coarse.s[2+k])
    push!(subbases_f, sb_fine.d[2+k], sb_fine.s[2+k])
  end

  # Per-component refinement maps: 
  # these are identity matrices if no refinement, or refinement matrix W if 
  # internal knots were added.
  W_list = Vector{SparseMatrixCSC{Float64}}(undef, length(subbases_c))

  # Helper: number of basis functions in a 1D subbasis
  _num_bfuncs(subbasis) = length(_iterable_for(subbasis))

  # Helper: get breakpoints if this subbasis has CubicMSplines; else `nothing`
  _breakpoints(subbasis) = begin
    marginals = _iterable_for(subbasis)
    isempty(marginals) && return nothing
    first_marginal = marginals[1]
    hasfield(typeof(first_marginal), :breakpoints) ?
    getfield(first_marginal, :breakpoints)::Vector{Float64} : nothing
  end

  for j in eachindex(subbases_c)
    subbasis_c = subbases_c[j]
    subbasis_f = subbases_f[j]
    bp_c = _breakpoints(subbasis_c)
    bp_f = _breakpoints(subbasis_f)

    if (bp_c === nothing) && (bp_f === nothing)
      # shifter or degenerate subbasis, so set W = identity matrix
      # check number of marginals match across both bases
      num_bfuncs_c = _num_bfuncs(subbasis_c)
      num_bfuncs_f = _num_bfuncs(subbasis_f)
      @assert num_bfuncs_f == num_bfuncs_c "number of functions changed on non-spline subbasis $j"
      W_list[j] = spdiagm(0 => ones(Float64, num_bfuncs_c))
    else
      @assert (bp_c !== nothing) && (bp_f !== nothing) "subbasis $j changed type; not a refinement"

      if length(bp_c) == length(bp_f) && all(bp_c .== bp_f)
        # unchanged MSpline subbasis, so return identity with correct size
        num_bfuncs_c = _num_bfuncs(subbasis_c)
        num_bfuncs_f = _num_bfuncs(subbasis_f)
        @assert num_bfuncs_f == num_bfuncs_c "subbasis $j unchanged knots but number of functions differs"
        W_list[j] = spdiagm(0 => ones(Float64, num_bfuncs_c))
      else
        # refined spline subbasis: build B-spline refinement S, 
        # then convert to M-spline refinement W with areas
        S = _refine_coeffs_matrix_1d(bp_c, bp_f)

        basis_c = BSplines.BSplineBasis(4, bp_c)
        basis_f = BSplines.BSplineBasis(4, bp_f)

        num_bfuncs_c = length(basis_c)
        num_bfuncs_f = length(basis_f)

        area_c = Vector{Float64}(undef, num_bfuncs_c)
        area_f = Vector{Float64}(undef, num_bfuncs_f)
        @inbounds for i = 1:num_bfuncs_c
          support_a, support_c = BSplines.support(basis_c[i])
          area_c[i] = (support_c - support_a) / 4
        end
        @inbounds for k = 1:num_bfuncs_f
          support_a, support_c = BSplines.support(basis_f[k])
          area_f[k] = (support_c - support_a) / 4
        end

        # Convert S (raw B-splines) to W (normalized M-splines) via exact areas
        W = Diagonal(area_f) * S * Diagonal(1.0 ./ area_c)

        # sanity check: match subbasis sizes
        @assert size(W, 2) == _num_bfuncs(subbasis_c) &&
                size(W, 1) == _num_bfuncs(subbasis_f) "subbasis $j refinement size mismatch"
        W_list[j] = W
      end
    end
  end

  # Kronecker in order reversed to match build_densvec column enumeration
  W_tensor = W_list[end]
  for j = (length(W_list)-1):-1:1
    W_tensor = sparse(kron(W_tensor, W_list[j]))
  end

  @assert size(W_tensor, 2) == length(pr_coarse)
  pr_fine = W_tensor * Float64.(pr_coarse)

  @assert all(pr_fine .≥ -1e-12) "negative probabilities after push-forward"
  @assert abs(sum(pr_fine) - sum(pr_coarse)) ≤ 1e-12 "mass not preserved"

  return pr_fine
end
