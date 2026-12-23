"""
    Y{T}

A price-quantity pair representing a point on either a supply or demand curve.

# Fields
- `p::T`: Price
- `q::T`: Quantity
"""
struct Y{T}
  p::T
  q::T
end
const MarketType{T} = Vector{Y{T}}
"""
    DiscreteBasis{T}

A collection of market types (price-quantity combinations) along with instrument support.
This structure represents all possible combinations of observed market outcomes
across different values of the instrumental variable.

# Fields
- `m::Vector{MarketType{T}}`: Vector of market types, where each market type
  contains price-quantity pairs for each instrument value
- `zsupp::Vector{Int}`: Support of the instrumental variable (z values)
"""
struct DiscreteBasis{T}
  m::Vector{MarketType{T}}
  zsupp::Vector{Int}
end
export Y, MarketType, DiscreteBasis

Base.length(db::DiscreteBasis) = length(db.m)

# Compact printing for Y
function Base.show(io::IO, y::Y{T}) where {T}
  print(io, "(p=$(y.p), q=$(y.q))")
end

# More compact printing for DiscreteBasis
function Base.show(io::IO, db::DiscreteBasis{T}) where {T}
  println(io, "DiscreteBasis{$T} with $(length(db.m)) elements")
  println(io, "  z support: ", db.zsupp)

  # print a preview of first few elements
  maxshow = min(length(db.m), 5)
  for i = 1:maxshow
    println(io, "  element[$i]: ", db.m[i])
  end
  if length(db.m) > maxshow
    println(io, "  … $(length(db.m) - maxshow) more elements")
  end
end

"""
    DiscreteBasis(copr::ConditionalProbability)

Construct a DiscreteBasis from a ConditionalProbability object.

Creates all possible combinations of price-quantity pairs across different
instrumental variable values. Each combination represents a potential
market type in the discrete basis.

# Arguments
- `copr::ConditionalProbability`: Conditional probability object containing
  the data support and probability distributions

# Returns
- `DiscreteBasis{T}`: A discrete basis with all market type combinations

# Throws
- `ArgumentError`: If there is not exactly one z column or if x columns are present
"""
function DiscreteBasis(copr::ConditionalProbability)
  df = copr.supp.df

  z_cols = zcols(copr.supp)
  x_cols = xcols(copr.supp)

  length(z_cols) == 1 ||
    throw(ArgumentError("Expected exactly one z column, got $(length(z_cols))"))
  isempty(x_cols) || throw(
    ArgumentError("Expected no x columns, got $(length(x_cols)): $x_cols"),
  )

  zcol = z_cols[1]
  z_values = sort(unique(df[!, zcol]))

  # Group row indices by z value
  z_groups = Dict{eltype(z_values),Vector{Int}}()
  for (i, z_val) in enumerate(df[!, zcol])
    push!(get!(z_groups, z_val, Int[]), i)
  end

  # Row index sets (one vector per z)
  z_row_indices = [z_groups[z] for z in z_values]

  # Build all combinations into MarketType{T}
  pT = nonmissingtype(eltype(df[!, copr.supp.p]))
  qT = nonmissingtype(eltype(df[!, copr.supp.q]))
  T = promote_type(pT, qT)
  m = Vector{MarketType{T}}()
  for combo in Iterators.product(z_row_indices...)
    element = MarketType{T}(undef, length(z_values))
    for (z_idx, row_idx) in enumerate(combo)
      p_val = df[row_idx, copr.supp.p]
      q_val = df[row_idx, copr.supp.q]
      @assert !ismissing(p_val) && !ismissing(q_val) "Missing p/q at row $row_idx"
      element[z_idx] = Y(T(p_val), T(q_val))
    end
    push!(m, element)
  end

  return DiscreteBasis(m, z_values)
end

# ──────────────────────────────────────────────────────────────────────
# Smooth Heterogeneity
# ──────────────────────────────────────────────────────────────────────

"""
    Seq

A sequence of marginal distributions for a single coefficient.
This is an alias for `AbstractVector{<:UnivariateDistribution}`.
"""
const Seq = AbstractVector{<:Distributions.UnivariateDistribution}

"""
    ZoutmanShifter

A tax instrument (coefficient equals the negative of the price slope).
"""
struct ZoutmanShifter end

"""
    ExcludedShifter() → Seq

Return `[Dirac(0.0)]`, the degenerate sequence placed on the structural equation
from which an instrument is excluded.
"""
ExcludedShifter() = [Dirac(0.0)]

export Seq, ZoutmanShifter, ExcludedShifter

"""
A SubBasis is EITHER:
- a `Seq` (vector of marginals) for a coefficient, OR
- a `ZoutmanShifter`.
"""
const SubBasis = Union{Seq,ZoutmanShifter}

"""
    SmoothBasis

Holds per-coefficient basis specifications for the **demand** (`d`) and **supply** (`s`)
equations.

- `d[1] = B0d`, `d[2] = B1d`
- `s[1] = B0s`, `s[2] = B1s`
- Instruments (`Z1, Z2, …`) are sent to one side via `side = "d" | "s"` in the 
  constructor; the opposite side receives a Dirac(0) sequence.

Each entry of `d` or `s` is a `SubBasis`: a `Seq` (vector of marginals) or a
`ZoutmanShifter`.

# Fields
  - `d::Vector{SubBasis}` in the order `[B0d, B1d, Z1, Z2, …]`
  - `s::Vector{SubBasis}` in the order `[B0s, B1s, Z1, Z2, …]`
  - `bdraw::Vector{Matrix}`: Sobol draws of the coefficients for each basis
    function (see `get_bdraw`)

# Notes
- The *k*-th instrument lives at `d[2+k]` and `s[2+k]`. Exactly one of these two
  positions will be a "true" shifter and the other a Dirac(0) sequence (exclusion).
"""
struct SmoothBasis
  d::Vector{SubBasis}
  s::Vector{SubBasis}
  bdraw::Vector{Matrix{<:Real}}
end

Base.length(sb::SmoothBasis) = length(build_densvec(sb.d, sb.s))

_is_z(sym::Symbol) = startswith(String(sym), "Z")
_zindex(sym::Symbol) =
  let m = match(r"^Z(\d+)$", String(sym))
    isnothing(m) ? typemax(Int) : parse(Int, m.captures[1])
  end

# types for SmoothBasis constructor:
const ZNT = NamedTuple{(:side, :sub),<:Tuple{<:AbstractString,<:SubBasis}}

"""
    SmoothBasis(pairs::Pair{Symbol,<:Union{Seq,ZNT}}...; num_bdraws::Int)

Construct a `SmoothBasis` from name-value pairs given in **any order** and
normalize them into aligned demand/supply vectors.

# Arguments
- `pairs...`:
  - Core coefficients (required):
    - `:B0d => Vector{<:UnivariateDistribution}`
    - `:B1d => Vector{<:UnivariateDistribution}`
    - `:B0s => Vector{<:UnivariateDistribution}`
    - `:B1s => Vector{<:UnivariateDistribution}`
  - Instruments (optional, any number):
    - `:Zk => (side = "d" | "s", sub = <Seq | ZoutmanShifter>)`
      where `k = 1,2, ...`. Pass a `Seq` for a random-coefficient
      instrument or `ZoutmanShifter()` for a tax instrument.
      The provided sub-basis is placed on the indicated side; the opposite side
      receives `ExcludedShifter()`.

# Returns
- `SmoothBasis`: with fields
  - `d = [B0d, B1d, Z1, Z2, ...]`
  - `s = [B0s, B1s, Z1, Z2, ...]`

# Throws
- `ErrorException` if any of `:B0d, :B1d, :B0s, :B1s` is missing or not a
  `Seq`, or if an instrument spec is not `(side = "d" | "s", sub = ...)`.

# Notes
- Instrument keys are discovered as `:Z1, :Z2, ...` and internally sorted by index.
"""
function SmoothBasis(pairs::Pair{Symbol,<:Union{Seq,ZNT}}...; num_bdraws::Int)
  dict = Dict{Symbol,Any}(pairs)
  req_coef = (:B0d, :B1d, :B0s, :B1s)

  # Validate required 4 coefficients
  for req in req_coef
    haskey(dict, req) || error("Missing required key: $req")
    val = dict[req]
    val isa Seq || error("$req must be a Seq; got $(typeof(val)).")
  end

  d = SubBasis[dict[:B0d], dict[:B1d]]
  s = SubBasis[dict[:B0s], dict[:B1s]]

  # Instruments (sorted Z1, Z2, ...)
  zkeys = sort([k for k in keys(dict) if _is_z(k)], by = _zindex)
  for zk in zkeys
    spec = dict[zk]
    (spec isa NamedTuple) ||
      error("$zk must be NamedTuple (side= ..., sub= ...).")
    (haskey(spec, :side) && haskey(spec, :sub)) ||
      error("$zk missing :side or :sub.")
    side, sub = spec.side, spec.sub
    if side == "s"
      push!(d, ExcludedShifter())
      push!(s, sub)
    elseif side == "d"
      push!(d, sub)
      push!(s, ExcludedShifter())
    else
      error("$zk :side must be \"s\" or \"d\"; got $(repr(side)).")
    end
  end

  bdraw = get_bdraw(d, s, num_bdraws)
  SmoothBasis(d, s, bdraw)
end
export SmoothBasis


# SMOOTHBASIS DRAWS
const MarginalOrShifter = Union{UnivariateDistribution,ZoutmanShifter}

_iterable_for(x::Seq) = x
_iterable_for(s::ZoutmanShifter) = (s,)

"""
    build_densvec(d, s) -> Vector{Tuple{Vararg{MarginalOrShifter}}}

Return a `Vector` whose items are tuples of `MarginalOrShifter` in the following order:
[B0d, B1d, B0s, B1s, Z1^d, Z1^s, Z2^d, Z2^s, ...].
"""
function build_densvec(d, s)
  seqs = SubBasis[]
  push!(seqs, d[1], d[2], s[1], s[2]) # B0d, B1d, B0s, B1s
  nZ = max(length(d), length(s)) - 2
  for k = 1:nZ
    push!(seqs, d[2+k], s[2+k])
  end
  iters = map(_iterable_for, seqs)
  return vec(collect(Iterators.product(iters...)))
end
export build_densvec

"""
    _sobol_quantile(dists::Tuple{Vararg{<:MarginalOrShifter}}, ndraws::Integer)

Given one tuple of `MarginalOrShifter` elements, return a
`length(dists) x ndraws` matrix of deterministic draws via Sobol inversion.
"""
function _sobol_quantile(
  dists::Tuple{Vararg{MarginalOrShifter}},
  ndraws::Integer,
)
  s = SobolSeq(length(dists))
  sdraws = hcat((next!(s) for _ = 1:ndraws)...) # length(dists) x ndraws uniforms
  x = Array{Float64}(undef, length(dists), ndraws)

  @inbounds for i = 1:length(dists)
    di = dists[i]

    if di isa UnivariateDistribution
      x[i, :] = quantile.(di, sdraws[i, :])

    elseif di isa ZoutmanShifter
      if isodd(i) # demand shifter -> negative of B1d (row 2)
        x[i, :] = -x[2, :]
      else # supply shifter -> negative of B1s (row 4)
        x[i, :] = -x[4, :]
      end

    else
      error("Unsupported element at slot $i: $(typeof(di))")
    end
  end

  return x
end

"""
    get_bdraw(d, s, ndraws::Int64)

Return a vector of length d_π (number of basis functions) where each element is 
a `D x ndraws` matrix.

Row order per matrix: [B0d, B1d, B0s, B1s, Z1^d, Z1^s, Z2^d, Z2^s, ...].
"""
get_bdraw(d, s, ndraws::Int64) =
  [_sobol_quantile(combo, ndraws) for combo in build_densvec(d, s)]
export get_bdraw

"""
    _find_z_indices(sb::SmoothBasis) -> Vector{Tuple{Int, Symbol}}

Return the row indices (in `build_densvec` / `bdraw` ordering) and sides of each
instrument in a SmoothBasis.

Row ordering is `[B0d, B1d, B0s, B1s, Z1^d, Z1^s, Z2^d, Z2^s, ...]`, so
instrument Zk has its demand slot at `2k+3` and supply slot at `2k+4` (one of 
which must be Dirac(0)).

# Returns
A vector of `(index, side)` tuples, e.g. `[(6, :s), (7, :d)]` means Z1 is a
supply shifter at row 6 and Z2 is a demand shifter at row 7.
"""
function _find_z_indices(sb::SmoothBasis)
  nZ = max(length(sb.d), length(sb.s)) - 2
  result = Tuple{Int,Symbol}[]
  for k = 1:nZ
    if _is_excluded(sb.d[2+k]) # instrument is a supply shifter
      push!(result, (2k + 4, :s))
    else # instrument is a demand shifter
      push!(result, (2k + 3, :d))
    end
  end
  return result
end

"""
    draw_random_coef(sb::SmoothBasis, pr::AbstractVector, n::Integer; rng=Random.default_rng())
→ Matrix{Float64}

Sampler for coefficients in supply/demand equations of `SmoothBasis`. Draws component
**counts** once via `Multinomial(n, pr/sum(pr))`.

Row order:
[B0d, B1d, B0s, B1s, Z1^d, Z1^s, Z2^d, Z2^s, ...].

# Notes:
- `pr` need not be pre-normalized.
"""
function draw_random_coef(
  sb::SmoothBasis,
  pr::AbstractVector,
  n::Integer;
  rng = Random.default_rng(),
)
  bfuncs = build_densvec(sb.d, sb.s) # Vector of tuples (each tuple is a basis function)
  K = length(bfuncs)
  @assert length(pr) == K "length(pr) ($(length(pr))) must equal number of components ($K)."

  D = length(bfuncs[1]) # rows per draw (B0d,B1d,B0s,B1s,Z1^d,Z1^s, …)

  # Draw basis function counts once via Multinomial
  s = sum(pr)
  counts = rand(rng, Multinomial(n, pr ./ s))  # Vector{Int} of length K

  # Allocate output (each column is one draw)
  B = Matrix{Float64}(undef, D, n)

  # Fill per-bfunc blocks
  col = 1
  @inbounds for k = 1:K
    m = counts[k]
    m == 0 && continue
    basisfunc = bfuncs[k]
    cols = col:(col+m-1)

    # get marginal draws
    @inbounds for i = 1:D
      marginal = basisfunc[i]
      if marginal isa UnivariateDistribution
        # Vectorized draw for this row's block
        B[i, cols] = rand(rng, marginal, m)'  # 1×m
      elseif marginal isa ZoutmanShifter
        i <= 4 && error("ZoutmanShifter cannot appear in core slots (i=$i).")
        B[i, cols] = isodd(i) ? -B[2, cols] : -B[4, cols]
      else
        error("Unsupported slot element $(typeof(marginal)) at row $i.")
      end
    end

    col += m
  end

  return B
end


# SMOOTHBASIS PRINTING 

# Decompose any affine wrapper into (shift, scale, base, is_affine)
function _decompose_affine(d::Distributions.LocationScale)
  μ = getfield(d, :μ)   # shift
  σ = getfield(d, :σ)   # scale
  base = getfield(d, :ρ)
  return (μ, σ, base, true)
end

_decompose_affine(d::Distributions.UnivariateDistribution) =
  (0.0, 1.0, d, false)


# Plain base distribution → "Name(p1, p2, …)"
_compact_base(d::Distributions.UnivariateDistribution) = begin
  nm = String(nameof(typeof(d)))
  ps = if d isa Distributions.Dirac
    (d.value,)
  else
    try
      Distributions.params(d)
    catch
      ()
    end
  end
  isempty(ps) ? nm : string(nm, "(", join(ps, ", "), ")")
end

# One distribution to "scale*Base(params) + shift" (suppressing 1* and +0)
function _compact_one(d::Distributions.UnivariateDistribution; tol = 1e-12)
  shift, scale, base, is_aff = _decompose_affine(d)
  s = _compact_base(base)
  if !is_aff ||
     (isapprox(scale, 1; atol = tol) && isapprox(shift, 0; atol = tol))
    return s
  end
  parts = String[]
  if !isapprox(scale, 1; atol = tol)
    push!(parts, string(scale, "*", s))
  else
    push!(parts, s)
  end
  if !isapprox(shift, 0; atol = tol)
    push!(parts, string(" + ", shift))
  end
  return join(parts, "")
end

# Detect Dirac(0)
_is_excluded(::Any) = false
function _is_excluded(x::Seq)
  length(x) == 1 &&
    (x[1] isa Distributions.Dirac) &&
    isapprox(getfield(x[1], :value), 0.0; atol = 0, rtol = 0)
end

# For a *sequence*: join _compact_one across items.
_fmt_seq(seq::AbstractVector{<:Distributions.UnivariateDistribution}) =
  join((_compact_one(d) for d in seq), ", ")

# print any SubBasis
function _fmt_subbasis(x::SubBasis)
  if x isa Seq
    return _fmt_seq(x)
  elseif x isa ZoutmanShifter
    return "Zoutman"
  else
    return string(typeof(x))
  end
end

# Active Z labels by side (demand or supply)
function _active_z_labels(sb::SmoothBasis, side::Symbol)
  labs = String[]
  nZ = max(length(sb.d), length(sb.s)) - 2
  for k = 1:nZ
    i = k + 2
    entry = (side === :d ? sb.d[i] : sb.s[i])
    _is_excluded(entry) || push!(labs, "Z$(k)")
  end
  labs
end

# Underline helper
_underline(io, title) =
  (println(io, title); println(io, repeat('─', ncodeunits(title))))

# The printed body (equations + basis specs)
function _print_smoothbasis(io::IO, sb::SmoothBasis)
  Zd = _active_z_labels(sb, :d)
  Zs = _active_z_labels(sb, :s)
  Zd_str = isempty(Zd) ? "1" : "1, " * join(Zd, ", ")
  Zs_str = isempty(Zs) ? "1" : "1, " * join(Zs, ", ")

  _underline(io, "Demand Equation")
  println(io, "q = (", Zd_str, ") B^d_Z − p B^d_p")
  println(io)

  _underline(io, "Supply Equation")
  println(io, "q = (", Zs_str, ") B^s_Z + p B^s_p")
  println(io)

  _underline(io, "Basis Specifications")
  println(io, "Demand Constant: ", _fmt_subbasis(sb.d[1]))
  println(io, "Supply Constant: ", _fmt_subbasis(sb.s[1]))
  println(io)

  println(io, "B^d_p: ", _fmt_subbasis(sb.d[2]))
  println(io, "B^s_p: ", _fmt_subbasis(sb.s[2]))
  println(io)

  nZ = max(length(sb.d), length(sb.s)) - 2
  for k = 1:nZ
    i = k + 2
    val = _is_excluded(sb.d[i]) ? sb.s[i] : sb.d[i]
    println(io, "Z$(k): ", _fmt_subbasis(val))
  end
  nothing
end

Base.show(io::IO, ::MIME"text/plain", sb::SmoothBasis) =
  _print_smoothbasis(io, sb)
Base.show(io::IO, sb::SmoothBasis) = _print_smoothbasis(io, sb)

Base.show(io::IO, d::Distributions.UnivariateDistribution) = begin
  println(io, _compact_one(d))
end
