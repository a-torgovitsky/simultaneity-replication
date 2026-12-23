function _check_range(r, name::String)
  if !all(isfinite.(r))
    @warn "$name is not finite: $r"
  end

  if isapprox(r[1], r[2])
    throw(ArgumentError("$name is not wide enough: $r"))
  end
end
