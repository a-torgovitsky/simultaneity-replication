"""
    Wald(copr::ConditionalProbability) -> Float64
    Wald(data::Data) -> Float64
    Wald(sp::SmoothModelParameter; quad::Bool = true) -> Float64

Compute the Wald estimator of the demand slope.

Calculates the instrumental variable estimator using the Wald formula:
(E[q|z=1] - E[q|z=0]) / (E[p|z=1] - E[p|z=0])

For `ConditionalProbability` and `Data`, requires a binary instrumental variable z ∈ {0,1}.

# Arguments
- `copr::ConditionalProbability`: Conditional probability object with binary z
- `data::Data`: Data object (will be converted to ConditionalProbability)
- `sp::SmoothModelParameter`: Smooth model parameter (uses reduced form coefficients)
- `quad::Bool`: If true, use quadrature for integration; otherwise use Sobol draws (default: true)

# Returns
- `Float64`: Wald estimate of demand slope

# Throws
- `AssertionError`: If z column is missing or not binary {0,1} (for ConditionalProbability/Data methods)
"""
function Wald(copr::ConditionalProbability)
  df = hcat(copr.supp.df, DataFrame(pr = copr.pr))

  @assert "z" in names(df) "Data must contain a column named :z"
  vals = unique(df.z)
  @assert (length(vals) == 2 && all(x -> x in (0, 1), vals)) (
    "Column :z must contain exactly the values 0 and 1"
  )

  coexp = combine(groupby(df, :z)) do sdf
    eq = sum(sdf.q .* sdf.pr) / sum(sdf.pr)
    ep = sum(sdf.p .* sdf.pr) / sum(sdf.pr)
    (; eq, ep)
  end
  sort!(coexp, [:z])
  return (coexp[2, :eq] - coexp[1, :eq]) / (coexp[2, :ep] - coexp[1, :ep])
end
export Wald

function Wald(data::Data)
  Wald(ConditionalProbability(data))
end

function Wald(sp::SmoothModelParameter; quad::Bool = true)
  rfc = ReducedFormCoeff(sp, 1; quad = quad)
  return rfc.coeffs[2] / rfc.coeffs[1]
end
