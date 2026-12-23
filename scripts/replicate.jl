# Run one task that produces exhibits in the paper and appendices, and write
# its outputs to <outdir>, with the settings used in the paper.
#
# Usage (from the repo root, where renv provides the R packages):
#   julia --project=. scripts/replicate.jl <task> <outdir>
#
# Tasks and exhibits:
#   fishnpasd      Table 1
#   fishad         Figure 7
#   fishas         Figure 9
#   fishdwl        Figure 10
#   fishweights    Figure 12
#   fishsmooth     Figures 13 and SA.15
#   retailsummary  Tables SA.3 and SA.4
#   retailexhibits Table 2 and Figure 14, from <outdir>/retail_opt_kappa.csv,
#                  which `make retailest` writes

using SupplyAndDemandWithHeterogeneity
using CSV, PrettyTables
import SupplyAndDemandWithHeterogeneity: with_log_file, fishnpasd_maketable

task, outdir = ARGS[1], ARGS[2]
mkpath(outdir)
qrange = (4, 12)

rscript(name, args...) = run(
  `Rscript $(joinpath(pkgdir(SupplyAndDemandWithHeterogeneity), "R", name)) $args`,
)

function fish_adas(stub, results, copr)
  @info "Results:\n" * pretty_table(String, results)
  fp = joinpath(outdir, "fish$(stub).csv")
  CSV.write(fp, results)
  fp_data = joinpath(outdir, "fish$(stub)-rawdata.csv")
  CSV.write(fp_data, copr.supp.df)
  rscript("fish$(stub)-plot.R", fp, fp_data)
end

tasks = Dict(
  "fishnpasd" => () -> begin
    results = fishnpasd()
    CSV.write(joinpath(outdir, "fishnpasd.csv"), results)
    fishnpasd_maketable(results, outdir)
    @info "Results:\n" * pretty_table(String, results)
  end,
  "fishad" => () -> fish_adas("ad", fishad(; grid_step = 0.01, qrange = qrange)...),
  "fishas" => () -> fish_adas("as", fishas(; grid_step = 0.01, qrange = qrange)...),
  "fishdwl" => () -> begin
    results = fishdwl(; grid_step = 0.01, grid_max = 0.20, qrange = qrange)
    @info "Results:\n" * pretty_table(String, results)
    fp = joinpath(outdir, "fishdwl.csv")
    CSV.write(fp, results)
    rscript("fishdwl-plot.R", fp)
  end,
  "fishweights" => () -> begin
    results = fishweights(; qrange = qrange)
    @info "Results:\n" * pretty_table(String, results)
    fp = joinpath(outdir, "fishweights.csv")
    CSV.write(fp, results)
    rscript("fishweights-plot.R", fp)
  end,
  "fishsmooth" => () -> begin
    results = fishsmooth(; ndraws = 100, exps = [:B1d, :B1s, :Z1, :all])
    @info "Results:\n" * pretty_table(String, results)
    CSV.write(joinpath(outdir, "fishsmooth.csv"), results)
    rscript("fishsmooth-plot.R", outdir)
  end,
  "retailsummary" => () -> retailsummary(outdir),
  "retailexhibits" => () -> begin
    fp = joinpath(outdir, "retail_opt_kappa.csv")
    retail_opt_kappa_table(fp)
    rscript("retail-discrete-welfare-plot.R", fp, "--l", "2")
  end,
)

haskey(tasks, task) ||
  error("unknown task $task; expected one of: $(join(sort(collect(keys(tasks))), ", "))")
clock() = Libc.strftime("%Y-%m-%d %H:%M:%S", time())
with_log_file(joinpath(outdir, "$task.log")) do
  @info "Started $task at $(clock())"
  tasks[task]()
  @info "Finished $task at $(clock())"
end
