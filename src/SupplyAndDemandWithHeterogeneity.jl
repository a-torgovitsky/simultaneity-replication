module SupplyAndDemandWithHeterogeneity

using DataFrames
using JuMP
using MathOptInterface
using Gurobi
using CSV
using StatsBase
using SparseArrays
using Random
using Distributions
using LinearAlgebra
using Printf
using Sobol
using HiGHS
using BSplines
using QuadGK
using Roots
using JLD2
using FixedEffectModels
using Logging
using LoggingExtras

# Structs for the key abstractions
include("data.jl")
include("copr.jl")
include("rfcoeff.jl")
include("basis.jl")
include("bspline.jl")
include("assumptions.jl")
include("model.jl")
include("target_parameters.jl")


# Operations on the structs
include("bounds.jl")
include("wald.jl")
include("manski.jl")

# Utilities
include("latex.jl")
include("input_checking.jl")
include("optimize.jl")
include("print.jl")
include("save.jl")

# Functions that produce the results
include("fishdgp.jl")
include("fishnpasd.jl")
include("fishad.jl")
include("fishas.jl")
include("fishdwl.jl")
include("fishsmooth.jl")
include("fishweights.jl")
include("retail.jl")
include("retailsummary.jl")

# set up gurobi environment
function __init__()
  try
    global GRB_ENV = Gurobi.Env()
  catch
    println("Failed to load Gurobi environment.")
  end
end

end # module SupplyAndDemandWithHeterogeneity
