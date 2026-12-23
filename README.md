# README for Fisher-Schultz Lecture: Supply and Demand with Market Heterogeneity (Ingvil Gaarder, Lancelot Henry de Frahan, Magne Mogstad, Alexander Torgovitsky, Oscar Volpe)

## Overview

The code in this replication package reproduces the empirical exhibits in the paper and its supplemental appendix. We provide the Fulton fish market data, Census population weights and state sales tax rates for 2006–2007 and 2015–2016. To build the retail panel from the raw data, researchers also need the NielsenIQ Retail Scanner files, Thomson Reuters ONESOURCE sales tax rates and a taxability crosswalk. Researchers with authorized access to the store or county panel can start from that panel.

We use Julia for the analysis, Gurobi to solve linear and quadratic programs, and R to draw the figures. Run the following commands from the root of the package. Each writes its exhibits to `output/`. With all inputs in place, `make` runs both.

- `make fish` produces exhibits that rely on the Fulton fish market data: Table 1 and Figures 7, 9, 10, 12, 13 and SA.15. They need only the data provided in this package, and should take about 1 hour on a standard 2026 laptop.
- `make retail` produces exhibits that rely on the licensed retail data (not provided in this package): Tables 2, SA.3 and SA.4 and Figure 14. `make retail` first checks the county panel built from the retail data, or builds the panel if it is missing; see [Retail scanner and sales tax data](#retail-scanner-and-sales-tax-data). Table 2 and Figure 14 rely on a simulation procedure that runs many thousands of linear programs in Julia, so we implement this on a cluster. See [Table 2 and Figure 14](#table-2-and-figure-14).

All other exhibits (Figures 1–6, 8 and 11) are schematic illustrations that don't use data, and are not produced by this package.

## Data Availability and Licensing

We have permission to use all the data in the paper and to redistribute the data included in this package. We will preserve the data and code for at least five years after publication.

The code is distributed under the [MIT license](LICENSE).

Graddy (1995) assembled the Fulton fish market data. The Angrist Data Archive makes them freely available for research with attribution. The population weights are derived from publicly available 2010 U.S. Census data.

The state sales tax rates in `data/retail-policy/expanded_state_sales.csv` were hand-collected for Gaarder and Henry de Frahan (2025). We distribute this file under the [Creative Commons Attribution 4.0 International License (CC BY 4.0)](https://creativecommons.org/licenses/by/4.0/). Please cite [Gaarder and Henry de Frahan (2025)](DATA_LICENSE.md) when using these rates.

We exclude the NielsenIQ and ONESOURCE files, the store and county panels derived from them and the taxability crosswalk because we do not have permission to redistribute them. See [Retail scanner and sales tax data](#retail-scanner-and-sales-tax-data) for instructions on requesting access.

### Summary of Data Availability

| Source | Files | Location | Provided | Citation |
| -- | -- | -- | -- | -- |
| “Daily Fulton Fish Market Data” | `fishdata.csv` | `data/` | TRUE | Graddy (1995); Angrist et al. (2000) |
| “NielsenIQ Retail Scanner Data” | Movement, store, UPC and product files | Kilts Center | FALSE | NielsenIQ (2018) |
| “Thomson Reuters ONESOURCE sales tax rates” | `AS_complete+.txt` | Thomson Reuters | FALSE | Thomson Reuters (2017) |
| 2010 Census population weights | `population.csv.gz` | `data/retail-geography/` | TRUE | U.S. Census Bureau (2010) and Missouri Census Data Center (Geocorr) |
| Taxability crosswalk | `Module_exemptions_by_state.dta`; `taxability.csv.gz` | `data/retail-policy/` | FALSE | Gaarder and Henry de Frahan (2025) |
| State sales tax rates | `expanded_state_sales.csv` | `data/retail-policy/` | TRUE | Gaarder and Henry de Frahan (2025) |

### Details on each Data Source

### Fulton fish market data

`data/fishdata.csv` is the daily Fulton fish market data assembled by Graddy (1995) and used by Angrist et al. (2000). It has 111 daily observations of the price and quantity of whiting, from December 2, 1991 to May 8, 1992. The data are available from the Angrist Data Archive, https://economics.mit.edu/people/faculty/josh-angrist/angrist-data-archive, as `fish.dta` under Angrist, Graddy, and Imbens (2000), and on Kathryn Graddy's website, https://www.kathryngraddy.org/research, under "Daily Fulton Fish Market Data". They are free to download and need no registration. The archive asks that users cite the source.

Three of the 16 columns enter the analysis.

| Column | Description |
| -- | -- |
| `price` | Log price |
| `qty` | Log quantity |
| `stormy` | Stormy weather at sea (1 for stormy, 0 otherwise), the instrument |

Datafile: `data/fishdata.csv` (provided)

### Retail scanner and sales tax data

The retail application uses an unbalanced panel of 2,111 counties and 249 product modules. Each observation records a two-year change ending in one of the ten semiannual periods from 2010 through 2014. We build it from the sources below, following Gaarder and Henry de Frahan (2025). We requested an exemption from public distribution of the licensed data and the panels derived from them. The taxability crosswalk links product tax treatment to NielsenIQ product modules.

**NielsenIQ Retail Scanner data (not provided).** We use weekly movement files, annual store and UPC-version files, and the product master for 2006–2016 (NielsenIQ, 2018). Apply through the [Kilts Center](https://www.chicagobooth.edu/research/kilts/research-data/nielseniq/processes), register the project and arrange for approved storage. We began registration under the University of Chicago subscription in August 2018 and had access on the university server by mid-September, about four weeks later. Ask the Kilts Center about the historical files before downloading. [The file list](scripts/retail/inputs.txt) gives the names used in the code.

The [posted prices](https://www.chicagobooth.edu/research/kilts/research-data/nielseniq/pricing) for one dataset are USD 3,000 for a three-year individual subscription and USD 4,000 for a one-year institutional subscription. Institutional prices can vary. Tenured and tenure-track faculty can subscribe individually and add up to two PhD students or postdoctoral researchers. An institutional subscription also covers students and postdoctoral researchers working under faculty supervision.

Disclaimer: Researcher(s)' own analyses calculated (or derived) based in part on data from Nielsen Consumer LLC and marketing databases provided through the NielsenIQ Datasets at the Kilts Center for Marketing Data Center at The University of Chicago Booth School of Business. The conclusions drawn from the NielsenIQ data are those of the researcher(s) and do not reflect the views of NielsenIQ. NielsenIQ is not responsible for, had no role in, and was not involved in analyzing and preparing the results reported herein.

**Thomson Reuters ONESOURCE sales tax rates (not provided).** We use 84 monthly U.S. sales and use tax files from January 2008 through December 2014 (Thomson Reuters, 2017). Contact [Thomson Reuters](https://tax.thomsonreuters.com/en/onesource/indirect-tax/rates) to request the historical Complete+ files (`AS_complete+.txt`) and a quote for academic use. Access requires a commercial agreement. Confirm eligibility, historical coverage, price and delivery time with the provider. We received the files in July 2017, about two weeks after ordering them.

**State sales tax rates (provided).** The series in `data/retail-policy/expanded_state_sales.csv` was hand-collected for Gaarder and Henry de Frahan (2025). It gives the monthly rate in percentage points for 44 states and the District of Columbia in 2006–2007 and 2015–2016. Each row identifies the state by name and FIPS code. The date is the first day of the month. These rates enter the 44-quarter store histories used for sample selection.

**Census population weights (provided).** We use 2010 Census block populations (U.S. Census Bureau, 2010) to weight local tax rates within counties. We obtained the crosswalks linking Census blocks to Census places and ZIP Code Tabulation Areas (ZCTAs) from the Missouri Census Data Center’s [Geographic Correspondence Engine (Geocorr)](https://mcdc.missouri.edu/applications/geocorr.html). The program [population.do](scripts/retail/population.do) combines [17 extracts for each geography](scripts/retail/population-inputs.txt) and sums block populations within each intersection of a state, county, Census place and ZCTA. We provide the resulting weights in `data/retail-geography/population.csv.gz`. No separate download is needed.

**Taxability crosswalk (not provided).** The crosswalk between product categories and their sales tax treatment, hand-collected for Gaarder and Henry de Frahan (2025), is available from the authors upon request, subject to the applicable data licensing agreements. We are happy to work with the journal's data replication team to facilitate access for researchers wishing to replicate our results within the limits of these agreements. The crosswalk consists of `data/retail-policy/Module_exemptions_by_state.dta` and `data/retail-policy/taxability.csv.gz`. You need the crosswalk only when starting from the raw files.

Gaarder and Henry de Frahan (2025) describe how the coding was collected and list the exemptions in their Table A.1. One of their sources was the online appendix of Kroft et al. (2024).

See [Preparing the retail data](scripts/retail/README.md) in `scripts/retail/README.md` for file organization, software and resource requirements. With the licensed raw files and the taxability crosswalk, run `make retailraw` as described there. With an authorized copy of the store panel, run `make retaildata ALL_PI="/path/to/all_pi.csv"`. With an authorized copy of the county panel at `data/all_pi_county_level.csv`, run `make retailcheck` and then `make retailsummary` for Tables SA.3 and SA.4.

Table 2 and Figure 14 also use the county panel; see [Table 2 and Figure 14](#table-2-and-figure-14).

## Dataset list

| Data file | Source | Notes | Provided |
|-----------|--------|-------|----------|
| `data/fishdata.csv` | Graddy (1995) | Input for Table 1 and Figures 7, 9, 10, 12, 13 and SA.15 | Yes |
| `data/retail-geography/population.csv.gz` | U.S. Census Bureau and Missouri Census Data Center (Geocorr) | 2010 population by state, county, Census place and ZIP Code Tabulation Area, used to weight local tax rates; input for `make retailraw` | Yes |
| `data/retail-policy/Module_exemptions_by_state.dta` | Gaarder and Henry de Frahan (2025) | State-by-module exemptions for the store price indices; input for `make retailraw`; available from the authors upon request | No |
| `data/retail-policy/taxability.csv.gz` | Gaarder and Henry de Frahan (2025) | Monthly taxability and reduced-rate coding by state and module, 2006–2016; input for `make retailraw`; available from the authors upon request | No |
| `data/retail-policy/expanded_state_sales.csv` | Gaarder and Henry de Frahan (2025) | Monthly state sales tax rates for 2006–2007 and 2015–2016; input for `make retailraw` | Yes |
| `data/all_pi.csv` | NielsenIQ, ONESOURCE and the four files above | Store panel. `make retailraw` writes it to `WORK/all_pi.csv`; a copy at `data/all_pi.csv`, or given as `ALL_PI`, is used to build the county panel | No |
| `data/all_pi_county_level.csv` | The store panel | County panel, built by `make retaildata` or `make retailraw`; input for Tables 2, SA.3 and SA.4 and Figure 14 | No |

## Computational requirements

### Software Requirements

Running `make` installs the required dependencies automatically. The programs create the directories they need. `make deps` installs the packages for the exhibits at the versions we used, checks the Julia and R versions, and checks that Gurobi has a license. `make fish` skips the Python environment, which only the sales tax exhibits need.

- Julia 1.12.5. `make` stops if it finds another version; point it to the right binary with, for example, `make JULIA_BIN="julia +1.12.5"`. The sales tax estimation results (for Table 2 and Figure 14) were computed with Julia 1.11.3, which was the latest version available on our computing cluster when we produced them. The cluster we use was recently migrated to new hardware and updated software, which now has Julia 1.12.5 available. All results except for the sales tax estimation were produced with Julia 1.12.5.
  - `make deps` installs the packages below, and their dependencies, from `Project.toml` and `Manifest.toml`.
  - BSplines (0.3.3)
  - CSV (0.10.15)
  - DataFrames (1.7.0)
  - Distributions (0.25.120)
  - FixedEffectModels (1.12.0)
  - Gurobi (1.7.4)
  - HiGHS (1.19.0)
  - JLD2 (0.6.3)
  - JuMP (1.26.0)
  - JuliaFormatter (1.0.62)
  - LanguageServer (4.5.1)
  - LinearAlgebra (1.12.0)
  - Logging (1.11.0)
  - LoggingExtras (1.2.0)
  - MathOptInterface (1.42.1)
  - OhMyREPL (0.5.31)
  - PrettyTables (2.4.0)
  - Printf (1.11.0)
  - QuadGK (2.11.2)
  - Random (1.11.0)
  - Revise (3.8.1)
  - Roots (2.2.10)
  - Sobol (1.5.0)
  - SparseArrays (1.12.0)
  - StatsBase (0.34.5)
  - SymbolServer (7.4.0)
- Gurobi 12.0.2. Gurobi.jl installs the Gurobi library itself, but Gurobi needs a license. Free academic licenses are available from https://www.gurobi.com. `make gurobi` checks the license.
- R 4.5.3. The programs that build the retail data require this version. For the exhibits, `make` warns, but continues, if it finds another version. To use a specific installation, put it first on the `PATH`, for example `PATH="/path/to/R-4.5.3/bin:$PATH" make`.
  - To save the figures as PDFs, R needs working Cairo support (`grDevices::cairo_pdf()`).
  - `make deps` installs the packages below, and their dependencies, from `renv.lock`.
  - collections (0.3.9)
  - data.table (1.17.8)
  - dplyr (1.1.4)
  - ggplot2 (3.5.2)
  - here (1.0.1)
  - lintr (3.3.0-1)
  - readr (2.1.5)
  - renv (1.1.1)
  - scales (1.4.0)
  - systemfonts (1.2.3)
  - tidyverse (2.0.0)
- Conda, for the sales tax exhibits. `make deps` uses it to create a Python 3.12.12 environment in `.conda-env/`. `scripts/retail/prepare.py` runs in that environment to check or build the county panel, and so does scriptflow, which runs the sales tax estimation procedure for Table 2 and Figure 14; see [Table 2 and Figure 14](#table-2-and-figure-14). `make fish` doesn't need conda. The package was tested with conda 25.5.1 but likely works with most recent versions.
  - `make deps` installs the packages below, and their dependencies, from `environment.yml` and `requirements-lock.txt`.
  - click (8.3.1)
  - numpy (2.4.4)
  - ruff (0.15.9)
  - [scriptflow](https://github.com/tlamadon/scriptflow) (9795107, by tlamadon)
- Building the county panel from the raw NielsenIQ and ONESOURCE files also requires x86-64 Linux, GCC, the tools to compile R packages and Stata/MP 16 with `ftools` and `gtools`. Both `make retailversions` and `make retailraw` install the packages in [`scripts/retail/renv.lock`](scripts/retail/renv.lock) in `WORK/library`. These are Rcpp (1.0.12), bit (4.6.0), bit64 (4.6.0-1), data.table (1.17.8) and readstata13 (0.11.0). See [Preparing the retail data](scripts/retail/README.md#software-and-resources).
- `pdflatex`, only to compile preview PDFs of Tables 1, 2, SA.3 and SA.4.
- The Roboto font, v3.015, for the fish market figures. Without it R silently draws them in another font. The `fonts` target in the `Makefile` says where to get it and how to install it.
- GNU Make and bash.

One way to get the right versions of Julia and R, along with the Roboto font, is [devenv](https://devenv.sh): run `devenv shell` from the repository root. The Gurobi license, conda and `pdflatex` still need to be set up separately.

### Controlled Randomness

- [x] The simulation code sets a seed for each dataset.

Only Table 2 and Figure 14 use random numbers: in the simulation procedure that chooses κ, simulated dataset `i` is drawn with seed `i` (`src/retail.jl`, line 518).

### Memory, Runtime, Storage Requirements

The fish market application can be run on a laptop. The storage and memory requirements for building the retail data and the time required for estimation make the full replication impractical on a desktop.

- [x] Storage exceeds 250 GB for a build from the raw files.

The `make fish` portion of the code was last run on a **14-core Apple M4 Max laptop with 36 GB of RAM and macOS 27.3**, and took approximately 1 hour.

**Retail data.** We used the Caslake and large-memory nodes on the University of Chicago's Midway3 cluster. The weekly files for monthly sales alone occupy about 4.5 TB uncompressed. Allow additional space for intermediate files. We estimate that building the county panel from the raw files takes several days or more, depending on disk throughput and the number of modules processed in parallel. The largest modules require more than 240 GiB of memory for the quarterly tax and semester calculations. We requested 260 GiB on a large-memory node. Starting with the store panel, aggregation to counties takes about five to ten minutes with eight CPUs and about 50 GiB of memory.

**Sales tax estimation.** We ran the simulations for Table 2 and Figure 14 on a Red Hat Linux cluster with 32 Intel nodes of 28 cores each, using the county panel as the primary input. They took about two weeks.

The current cluster has 20 Intel nodes with 72 cores and 512 GB of RAM each. It runs Red Hat Enterprise Linux 9.6 and has Julia 1.12.5 and R 4.5.3 available.

## Description of programs/code

- `Makefile` installs the dependencies and runs every task. Each task writes its exhibits to `output/` and its console output to `output/logs/<task>.log`.
- `scripts/replicate.jl` runs an exhibit task with the settings used in the paper. Its arguments are `julia --project=. scripts/replicate.jl <task> <outdir>`. The `Makefile` calls it once per exhibit task.
- `src/` is the Julia package `SupplyAndDemandWithHeterogeneity`.
  - `data.jl` loads the data. `model.jl`, `basis.jl`, `bspline.jl`, `copr.jl`, `assumptions.jl` and `target_parameters.jl` set up the models, the assumptions and the target parameters. `bounds.jl` and `optimize.jl` build and solve the linear programs that give the bounds.
  - `fishnpasd.jl`, `fishad.jl`, `fishas.jl`, `fishdwl.jl`, `fishweights.jl`, `fishsmooth.jl` and `fishdgp.jl` produce the fish market results. `retailsummary.jl` and `rfcoeff.jl` produce Tables SA.3 and SA.4. `retail.jl` holds the sales tax estimation code for the results shown in Table 2 and Figure 14.
- `R/` holds the scripts that draw the figures.
- `scriptflow_ghmtv/` is a Python package that runs the estimation routine for Table 2 and Figure 14 using `scriptflow`, on a cluster or local machine.
- `scripts/retail/` and `R/retail-data.R` build the county panel from the licensed raw files. `scripts/retail/prepare.py` runs the build and checks that it has the expected format and dimensions; see [Preparing the retail data](scripts/retail/README.md).

### License for Code

The code is licensed under the MIT license. See `LICENSE` for details.

## Instructions to Replicators

1. Install Julia 1.12.5, R 4.5.3 and `pdflatex`, and obtain a Gurobi license. Install the Roboto font to match the figures in the paper exactly. The sales tax application also requires Conda. See [Software Requirements](#software-requirements).
2. For the sales tax exhibits, put the county panel at `data/all_pi_county_level.csv`, or set up the store panel or the raw files so that `make` can build it, as described in [Retail scanner and sales tax data](#retail-scanner-and-sales-tax-data).
3. From the repository root, run `make`. It installs the dependencies and then writes every exhibit to `output/`. To run the sales tax estimation, first set up your cluster as described in [Table 2 and Figure 14](#table-2-and-figure-14). If you have only the data provided with the package, run `make fish` for the fish market exhibits.

### Details on various programs

- `make` runs `make fish` and then `make retail`.
- `make <task>` runs one task. The tasks are listed in [List of tables and programs](#list-of-tables-and-programs) and at the top of the `Makefile`.
- A task is skipped if all the exhibits it writes already exist. Delete one to rerun the task.
- `make -j 4` runs up to four tasks at once. The fish market tasks are independent of each other.
- `make` stops at the first task that fails. `make -k` runs the remaining tasks anyway.

### Table 2 and Figure 14

Results in Panel B of Table 2 and Figure 14 are produced with the limited information estimator for the sales tax application, with the tuning parameter κ chosen by the procedure in the supplemental appendix ("Choosing the tuning parameter"). For each specification, the procedure simulates 200 datasets from the fitted full information model, computes bounds on each at 41 values of κ, and picks the κ with the smallest root mean squared error. Panel A of Table 2 is the constant coefficients benchmark, from linear IV on the county panel.

`make retail` runs this in two tasks:

- `make retailest` runs the estimation procedure with the `opt_kappa` flow in `scriptflow_ghmtv/`, and copies its results to `output/retail_opt_kappa.csv`. The flow writes its intermediate files to `output/opt_kappa/` and skips any job whose output already exists, so if it is interrupted, running `make retailest` again picks up where it stopped. Changing the county panel or `OPT_KAPPA_ARGS` clears the intermediate files and restarts the calculation.
- `make retailexhibits` writes Table 2 (`output/retail_opt_kappa.tex`) and Figure 14 (`output/retail_opt_kappa_welfare_bc_l2.pdf`) from the results CSV. It also reads the county panel to estimate Panel A of Table 2.

By default the flow submits its jobs to a Slurm cluster. First set the account, partition, Julia module and wall time for your cluster at the top of `scriptflow_ghmtv/sflow.py`. Use `make retailest SFLOW_MODE=hpc` for a PBS cluster, or `SFLOW_MODE=local` to run the jobs on one machine. We have only run the full procedure on a cluster, and we anticipate that most local machines will not be able to run this due to memory requirements.

## List of tables and programs

The provided code reproduces:

- [ ] All numbers provided in text in the paper
- [ ] All tables and figures in the paper
- [x] Selected tables and figures in the paper, as explained and justified below.

The code reproduces every table and figure that uses data. Figures 1–6, 8 and 11 are schematic illustrations that don't use data, and they are not produced by this package.

The line number is where `scripts/replicate.jl` defines the task. Output files are in `output/`. Each table also gets a preview PDF, `<name>-view.pdf`.

| Figure/Table # | `make` task | Program | Line Number | Output file | Note |
|----------------|-------------|---------|-------------|-------------|------|
| Table 1 | `fishnpasd` | `src/fishnpasd.jl` | 40 | `fishnpasd.tex` | |
| Figure 7 | `fishad` | `src/fishad.jl`, `R/fishad-plot.R` | 46 | `fishad.pdf` | |
| Figure 9 | `fishas` | `src/fishas.jl`, `R/fishas-plot.R` | 47 | `fishas.pdf` | |
| Figure 10 | `fishdwl` | `src/fishdwl.jl`, `R/fishdwl-plot.R` | 48 | `fishdwl.pdf` | |
| Figure 12 | `fishweights` | `src/fishweights.jl`, `R/fishweights-plot.R` | 55 | `fishweights.pdf` | |
| Figure 13 | `fishsmooth` | `src/fishsmooth.jl`, `R/fishsmooth-plot.R` | 62 | `fishsmooth.pdf` | |
| Table 2 | `retailest`, then `retailexhibits` | `scriptflow_ghmtv/sflow.py` (`flow_opt_kappa`), `src/retail.jl` | 69 | `retail_opt_kappa.tex` | Requires licensed data |
| Figure 14 | `retailest`, then `retailexhibits` | `scriptflow_ghmtv/sflow.py` (`flow_opt_kappa`), `src/retail.jl`, `R/retail-discrete-welfare-plot.R` | 69 | `retail_opt_kappa_welfare_bc_l2.pdf` | Requires licensed data |
| Table SA.3 | `retailsummary` | `src/retailsummary.jl` | 68 | `summary_stats.tex` | Requires licensed data |
| Table SA.4 | `retailsummary` | `src/retailsummary.jl`, `src/rfcoeff.jl` | 68 | `retail_rfcoeff.tex` | Requires licensed data |
| Figure SA.15 | `fishsmooth` | `src/fishsmooth.jl`, `R/fishsmooth-plot.R` | 62 | `fishsmooth-each.pdf` | |
| Figures 1–6, 8, 11 | n.a. (no data) | | | | Schematic illustrations; not produced by this package |

### Numbers in the text

The observed ranges of log prices and log quantities are the minima and maxima of `price` and `qty` in `data/fishdata.csv`. The 79 days with `stormy = 0` and 32 days with `stormy = 1` yield 2,528 pairs. Two pairs have the same price on both days.

For the comparison in Figure 12, use `output/fishweights.csv` and keep rows with `pr > 1e-15`, as in `R/fishweights-plot.R`. Divide the mean of `slope` weighted by `wald` by the mean weighted by `pr` and take the absolute value. For Figure 13, use the rows with `exp = common` in `output/fishsmooth.csv`. The average demand slope is the negative of `lb` for `source = TRUE`. The Wald estimand is `lb` for `source = WALD`.

## References

Angrist, J. D., K. Graddy, and G. W. Imbens (2000): “The Interpretation of Instrumental Variables Estimators in Simultaneous Equations Models with an Application to the Demand for Fish,” *The Review of Economic Studies*, 67, 499–527.

Gaarder, I. and L. Henry de Frahan (2025): “The Welfare Effect of Marginal and Nonmarginal Changes in Sales Taxes in the U.S.,” Working Paper 2025-83, Becker Friedman Institute.

Graddy, K. (1995): “Testing for Imperfect Competition at the Fulton Fish Market,” *The RAND Journal of Economics*, 26, 75–92.

Kroft, K., J.-W. P. Laliberté, R. Leal-Vizcaíno, and M. J. Notowidigdo (2024): “Salience and Taxation with Imperfect Competition,” *Review of Economic Studies*, 91, 403–437.

Missouri Census Data Center: [*Geocorr: Geographic Correspondence Engine*](https://mcdc.missouri.edu/applications/geocorr.html). Crosswalks from 2010 Census blocks to Census places and ZIP Code Tabulation Areas.

NielsenIQ (2018): *Retail Scanner Data*, 2006–2016. [Kilts Center for Marketing, University of Chicago Booth School of Business](https://www.chicagobooth.edu/research/kilts/research-data/nielseniq). Accessed September 2018.

Thomson Reuters (2017): *ONESOURCE U.S. Sales and Use Tax Rates*, Complete+ monthly files, January 2008–December 2014. [Thomson Reuters](https://tax.thomsonreuters.com/en/onesource/indirect-tax/rates). Received July 2017.

U.S. Census Bureau (2010): *2010 Census, Summary File 1*, block population counts. [Technical documentation](https://www2.census.gov/programs-surveys/decennial/2010/technical-documentation/complete-tech-docs/summary-file/sf1.pdf).
