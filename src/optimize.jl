"""
    _create_jump_model(optimizer_constructor, settings::Dict) -> Model

Internal helper to create a JuMP model with optimizer attributes.

# Arguments
- `optimizer_constructor`: Optimizer constructor function (e.g., HiGHS.Optimizer)
- `settings::Dict`: Dictionary mapping parameter names to values

# Returns
- `Model`: Configured JuMP model

# Errors
- Throws an error if a parameter name or value is invalid
"""
function _create_jump_model(optimizer_constructor, settings::Dict)
  try
    m = Model(optimizer_with_attributes(optimizer_constructor, settings...))
    return m
  catch e
    error("Failed to set optimizer attributes: $(e.msg)")
  end
end

"""
    start_gurobi(settings::Dict = Dict("OutputFlag" => 0)) -> Model

Initialize a Gurobi optimization model with configurable settings.

Creates a new Gurobi model and applies the provided optimizer attributes.
By default, output is suppressed for clean execution.

# Arguments
- `settings::Dict`: Dictionary mapping Gurobi parameter names to values.
  Default: `Dict("OutputFlag" => 0)`

# Returns
- `Model`: Configured Gurobi model ready for variable and constraint definitions

# Errors
- Throws an error if a parameter name or value is invalid for Gurobi
"""
function start_gurobi(settings::Dict = Dict("OutputFlag" => 0))
  _create_jump_model(() -> Gurobi.Optimizer(GRB_ENV), settings)
end

"""
    start_highs(settings::Dict = Dict("output_flag" => false)) -> Model

Initialize a HiGHS optimization model with configurable settings.

Creates a new HiGHS model and applies the provided optimizer attributes.
By default, output is suppressed for clean execution.

# Arguments
- `settings::Dict`: Dictionary mapping HiGHS parameter names to values.
  Default: `Dict("output_flag" => false)`

# Returns
- `Model`: Configured HiGHS model ready for variable and constraint definitions

# Errors
- Throws an error if a parameter name or value is invalid for HiGHS
"""
function start_highs(settings::Dict = Dict("output_flag" => false))
  _create_jump_model(HiGHS.Optimizer, settings)
end

"""
    start_optimizer(oss::Bool, settings::Dict = Dict(...)) -> Model

Create an optimizer model (Gurobi or HiGHS) with optional settings.

By default, output is suppressed: HiGHS uses `output_flag => false` and
Gurobi uses `OutputFlag => 0`.

# Arguments
- `oss::Bool`: If `true`, use HiGHS; if `false`, use Gurobi
- `settings::Dict`: Dictionary of optimizer settings.
  Default: `Dict("output_flag" => false)` for HiGHS, `Dict("OutputFlag" => 0)` for Gurobi

# Returns
- `Model`: Configured optimizer model
"""
function start_optimizer(
  oss::Bool,
  settings::Dict = Dict(oss ? ("output_flag" => false) : ("OutputFlag" => 0)),
)
  return oss ? start_highs(settings) : start_gurobi(settings)
end

"""
    minmax_safe(m::Model) -> NamedTuple{(:min, :max), Tuple{Float64, Float64}}

Safely compute both minimum and maximum of the objective function.

Optimizes the model in both MIN and MAX directions using safe optimization
that handles infeasible and unbounded cases.

# Arguments
- `m::Model`: JuMP model with objective function defined

# Returns
- Named tuple with `min` and `max` fields containing optimal values (or NaN if failed)
"""
function minmax_safe(m::Model)
  bds = [NaN, NaN]
  for (i, s) in enumerate([MOI.MIN_SENSE, MOI.MAX_SENSE])
    set_objective_sense(m, s)
    bds[i], _ = optsafe(m)
  end
  return (min = bds[1], max = bds[2])
end

"""
    optsafe(m::Model) -> Tuple{Float64, MOI.TerminationStatusCode}

Safely optimize a model with comprehensive error handling.

Handles various termination statuses including infeasible, unbounded,
and dual infeasible cases. Returns appropriate values for each case.

# Arguments
- `m::Model`: JuMP model to optimize

# Returns
- Tuple of (objective value, termination status)
  - Objective value: optimal value, ±Inf for unbounded, or NaN if infeasible;
    other statuses raise an error
  - Termination status: MOI status code
"""
function optsafe(m::Model)
  optimize!(m)
  st = termination_status(m)
  sense = MathOptInterface.get(m, MathOptInterface.ObjectiveSense())
  v = NaN
  if st == MOI.OPTIMAL
    v = objective_value(m)
  elseif st == MOI.DUAL_INFEASIBLE ||
         st == MOI.INFEASIBLE_OR_UNBOUNDED ||
         st == MOI.INFEASIBLE
    if isfeasible(m)
      v = (sense == MOI.MIN_SENSE) ? -Inf : Inf
    else
      @warn (
        "Suspected infeasibility: $sense was $st and failed feasibility check"
      )
    end
  else
    error("$sense was $st")
  end
  return v, st
end

"""
    isfeasible(m::Model) -> Bool

Check if a model has a feasible solution.

Replaces the objective with 0 and solves.

# Arguments
- `m::Model`: JuMP model to test

# Returns
- `Bool`: `true` if model is feasible, `false` otherwise
"""
function isfeasible(m::Model)
  @objective(m, Min, 0)
  optimize!(m)
  status = termination_status(m)
  if status == MOI.OPTIMAL || status == MOI.FEASIBLE_POINT
    return true
  else
    return false
  end
end
