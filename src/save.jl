"""
    generate_timestamp() -> String

Generate a timestamp string suitable for directory names.

# Returns
- `String`: Timestamp in format "DD-MMM-YY-at-HH-MM-SS"
"""
function generate_timestamp()::String
  return Libc.strftime("%d-%b-%y-at-%H-%M-%S", time())
end

"""
    _record_range(results::DataFrame, col::Union{Symbol,Vector{Symbol}}, range::Tuple{Real,Real}, name::String) -> DataFrame

Record parameter ranges in results DataFrame for specific assumption columns.

# Arguments
- `results::DataFrame`: Results to modify
- `col`: Column(s) indicating when assumption is active
- `range`: Parameter range to record
- `name::String`: Name for the new column

# Returns
- Modified DataFrame with new range column
"""
function _record_range(
  results::DataFrame,
  col::Union{Symbol,Vector{Symbol}},
  range::Tuple{Real,Real},
  name::String,
)
  if col isa Symbol
    v = hasproperty(results, col) ? results[!, col] : falses(nrow(results))
  else
    # Multiple columns - true if ANY column is true
    v = falses(nrow(results))
    for c in col
      if hasproperty(results, c)
        v .|= results[!, c]
      end
    end
  end

  results[!, name] = ifelse.(v, Ref(range), missing)
  return results
end

"""
    fplocal() -> String

Get the local file path to the package directory.

# Returns
- `String`: Path to parent directory of src/
"""
function fplocal()
  joinpath(@__DIR__, "..")
end
