# Prepare the retail data

The retail application uses a panel of counties and product modules observed every six months from 2010 through 2014. The file `data/all_pi_county_level.csv` contains 3,994,604 observations for 2,111 counties and 249 product modules. The programs below construct the panel following Gaarder and Henry de Frahan (2025).

Run the commands from the package root. For licensed files, use a machine and storage approved by the data providers. After [setting up the software](#software-and-resources), choose the command that corresponds to the files you have.

| Starting point | Command | Result |
| --- | --- | --- |
| Raw NielsenIQ and ONESOURCE files | `make retailraw` with [the paths below](#building-from-the-raw-files) | Construct and check the county panel. |
| An authorized copy of the paper's store panel | `make retaildata ALL_PI="/path/to/all_pi.csv"` | Aggregate stores to counties and check the county panel. |
| The county panel at `data/all_pi_county_level.csv` | `make retailcheck` | Check the format and sample counts without starting a build. |

`make retailcheck` reads the county file without changing it. It checks the 21 columns, numeric values, semester dates, and store counts. It also checks that each county, module and semester combination appears at most once and that the panel has the dimensions reported in Table SA.3.

`make retail` checks the county panel, builds it first if it is missing, and then produces the sales tax exhibits: Tables 2, SA.3 and SA.4 and Figure 14. See the [main README](../../README.md) for those steps and the software they use.

## Data access

We supply the [state sales tax rates and population weights](#policy-and-population-inputs). The taxability crosswalk is available from the authors upon request; see the [main README](../../README.md#retail-scanner-and-sales-tax-data). To start from the underlying transactions and tax rates, obtain the following raw files.

1. Request the 2006–2016 NielsenIQ Retail Scanner weekly movement files, annual store and UPC-version files, and product master through the [Kilts Center](https://www.chicagobooth.edu/research/kilts/research-data/nielseniq/processes).
2. Request the 84 monthly U.S. sales and use tax rate files for January 2008 through December 2014 from [Thomson Reuters ONESOURCE](https://tax.thomsonreuters.com/en/onesource/indirect-tax/rates). The calculation uses the historical `AS_complete+.txt` files.

Set `RAW` to the parent directory of `nielsen/` and `Tax_data/`. Its default is `data/raw/`. You can link files from where they are stored. Keep the leading zeros in group and module codes. The build checks that all [3,109 required files](inputs.txt) are present and nonempty. The following examples show how to name the files and directories.

```text
nielsen/products.tsv
nielsen/2006/Annual_Files/stores_2006.tsv
nielsen/2006/Annual_Files/rms_versions_2006.tsv
nielsen/2006/Movement_Files/0501_2006/1272_2006.tsv
Tax_data/0108 AS_completeplus/AS_complete+.txt
Tax_data/2014/1214 AS_completeplus/AS_complete+.txt
```

## Software and resources

The preparation programs use GNU Make, Bash and the conda environment that `make` creates in `.conda-env/`. Both builds use the same R 4.5.3 and `data.table` 1.17.8 as the exhibits. Put the `Rscript` for R 4.5.3 first on your `PATH`. By default, `make` installs the R packages from [`renv.lock`](../../renv.lock). See the [main README](../../README.md#software-requirements) for details.

If you only want to prepare the retail data, you can skip the packages used solely for the exhibits. Run the following from the package root before running `make` in the same shell. With this option, `renv` may report that some packages listed in the project lockfile are missing.

```sh
Rscript -e 'renv::restore(packages = "data.table", prompt = FALSE)'
export RETAIL_RSCRIPT=Rscript
```

If you already have `data.table` 1.17.8 installed outside the project library, you can instead set `RETAIL_RSCRIPT="/path/to/R-4.5.3/bin/Rscript --vanilla"` when you call `make`. The program checks both versions before building the data.

### Building from the raw files

The full build also requires x86-64 Linux, GCC, the tools to compile R packages and Stata/MP 16. Set `STATA` to the path to `stata-mp` if it is outside the search path.

Run the following once in Stata to install the merge and collapse commands.

```stata
net install ftools, from("https://raw.githubusercontent.com/sergiocorreia/ftools/7c5153e714839903b730ca241c17c22900f3afa4/src")
ftools, compile
net install gtools, from("https://raw.githubusercontent.com/mcaceresb/stata-gtools/3bec8f02e2714cdc61c456f8182fee21bc9047d0/build")
```

You can check the installation before obtaining the licensed files. The following command installs the [R packages for the raw files](renv.lock) in `WORK/library`, checks that they load and verifies that Stata can find `fmerge` and `gcollapse`.

```sh
make retailversions WORK="/path/to/work"
```

Once you have the files, use the same work directory to build the panel. This command also performs the installation and checks above if you skipped them.

```sh
make retailraw RAW="/path/to/raw" WORK="/path/to/work"
```

On the first run the program uses conda to install [`sysroot_linux-64` 2.17, build `h4a8ded7_13`](https://anaconda.org/conda-forge/sysroot_linux-64/files?version=2.17) in a temporary environment. It then [builds and tests](build-math.py) the logarithm and exponential routines used for the price and quantity indices.

If the machine has restricted internet access, run `make retailversions` and the following command in advance on a compatible system. Both machines need access to the project directory, `WORK` and the `renv` package cache. Use the same `RETAIL_RSCRIPT` setting on both. To use an existing conda environment with the specified package, append `--prefix /path/to/environment` to the command.

```sh
.conda-env/bin/python scripts/retail/build-math.py "/path/to/work/math"
```

The weekly files used to construct monthly sales alone total about 4.5 TB uncompressed. Allow additional space for intermediate and temporary files. For the quarterly tax and semester calculations, allow more than 240 GiB of memory for the largest modules. The default processes one module at a time. Increase `RETAIL_JOBS` to run modules concurrently if memory permits. For county aggregation with eight CPUs, allow about 50 GiB of memory.

### Restarting a build

`make retailraw` starts from the licensed raw files and reuses completed steps in `WORK` (default `data/retail-work/`). The program records file sizes and timestamps there to check that the inputs, programs and executables have not changed. Use a new, empty work directory if these files change or if you want to repeat the entire calculation.

Both builds check the new county file before saving it. If the new file differs from an existing copy, the program stops and keeps the existing file. To save a new version, move the existing copy to another location and rerun the build.

`make retaildata` reuses a county file that is already up to date. If it needs to construct the file, it uses `ALL_PI`, then `data/all_pi.csv` if present, and otherwise the raw files. To repeat the aggregation from a specific store file even if a newer county file exists, run `make -B retaildata ALL_PI="/path/to/all_pi.csv"`.

## Sample construction

The [build program](prepare.py) uses the [module selection](sample-modules.txt) and [module lists](modules.json) to determine which files to process and in what order.

1. **Sales.** For each store and module, we compute [average weekly sales by month](monthly.do) and [sum these averages within quarters](sales.R).
2. **Prices and quantities.** We use weekly movement and UPC characteristics to construct [price](price-common.R) and [quantity](quantity.R) indices. We also [chain the quarterly indices](chain.do) used to select the store sample.
3. **Taxes.** We aggregate [local tax rates](county-rates.do) to counties using Census population weights. The [module exemptions](module-taxes.do) determine tax coverage for the chained indices. For the [quarterly tax measure](quarterly-taxes.R), we apply the monthly taxability and reduced-rate calendar and weight monthly rates by total monthly sales. For 2006–2007 and 2015–2016 we combine the observed state rate with the local component from January 2008 and December 2014, respectively.
4. **Store sample.** We [average quarters within semesters](semester.R) and form [overlapping two-year changes](store-panel.R) ending in 2010–2014.
5. **County panel.** The [county calculation](../../R/retail-data.R) keeps store observations with `non_imp_tax_strong == 1`. Within state, county, module and semester, it averages log prices, log quantities, log taxes and their two-year changes using current sales as weights. Each mean uses observations with both a value and a weight. The program sums base-period and current sales and counts distinct stores. [Julia](../../src/data.jl) demeans the changes within region, module and period.

### Variables in the store panel

The build writes `WORK/all_pi.csv` with the 22 fields used by the [county calculation](../../R/retail-data.R).

| Purpose | Fields |
| --- | --- |
| Identify a store, its location, module and period | `store_code_uc`, `fips_state`, `fips_county`, `product_module_code`, `year`, `semester`, `cal_time` |
| Identify groups used in the county panel | `module_by_time`, `module_by_state`, `region_by_module_by_time`, `division_by_module_by_time` |
| Measure prices, quantities and taxes | `ln_pricei2`, `ln_cpricei2`, `ln_quantity3`, `ln_sales_tax` and the two-year change in each (prefix `DL.`) |
| Select stores and aggregate sales | `non_imp_tax_strong`, `base.sales`, `sales` |

## Policy and population inputs

The three policy files contain the taxability coding and state sales tax rates hand-collected for Gaarder and Henry de Frahan (2025). The first two form the taxability crosswalk, which is not included and is available from the authors upon request. The package includes the other two files below.

| File | Contents |
| --- | --- |
| `data/retail-policy/Module_exemptions_by_state.dta` | State-by-module exemption matrix for the store price indices. |
| `data/retail-policy/taxability.csv.gz` | Monthly taxability and reduced-rate coding for 275 modules in 48 states, 2006–2016. |
| `data/retail-policy/expanded_state_sales.csv` | Monthly state sales tax rates for 2006–2007 and 2015–2016. |
| `data/retail-geography/population.csv.gz` | 2010 population by state, county, Census place and ZIP Code Tabulation Area before matching to ONESOURCE geographies. |

The included file contains all 92,929 Census weights needed for the build. We obtained the [34 geographic crosswalk extracts](population-inputs.txt) from the Missouri Census Data Center’s [Geographic Correspondence Engine (Geocorr)](https://mcdc.missouri.edu/applications/geocorr.html). Seventeen link 2010 Census blocks to Census places and 17 link the same blocks to ZIP Code Tabulation Areas (ZCTAs).

To reconstruct the weights separately, place these extracts in the `Geography crosswalks/` directory under their parent directory. Create a work directory containing an empty `Geography crosswalks/` subdirectory. From the package root, run the [Census program](population.do) in Stata.

```stata
do scripts/retail/population.do "/path/to/crosswalk-parent" "/path/to/work" "/path/to/population.csv"
```

## References

Gaarder, I. and L. Henry de Frahan (2025): “The Welfare Effect of Marginal and Nonmarginal Changes in Sales Taxes in the U.S.”
