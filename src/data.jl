"""
A struct that defines the format we expect data to take in the simultaneity
problem:
  - `p` (prices)
  - `q` (quantity)
  - `z` (instruments)
  - `x` (covariates)

Both `z` and `x` can be multiple columns.
The `zsel` and `xsel` functions help find them.
"""
struct Data
  df::DataFrame
  p::String
  q::String
  zsel::Function
  xsel::Function
end

function Data(
  df::DataFrame;
  p::String = "p",
  q::String = "q",
  zsel::Function = nm -> startswith(String(nm), "z"),
  xsel::Function = nm -> startswith(String(nm), "x"),
)
  @assert p in names(df) "missing required column: $p"
  @assert q in names(df) "missing required column: $q"
  Data(df, p, q, zsel, xsel)
end

"""
    p(data::Data) -> Vector

Extract the price column from the Data struct.
"""
p(s::Data) = s.df[!, s.p]

"""
    q(data::Data) -> Vector

Extract the quantity column from the Data struct.
"""
q(s::Data) = s.df[!, s.q]

"""
    zcols(data::Data) -> Vector{String}

Get the names of all instrument columns (z variables) based on the selection function.
"""
zcols(s::Data) = names(s.df, s.zsel)

"""
    xcols(data::Data) -> Vector{String}

Get the names of all covariate columns (x variables) based on the selection function.
"""
xcols(s::Data) = names(s.df, s.xsel)

"""
    zdim(data::Data) -> Int

Get the number of instrument variables.
"""
zdim(s::Data) = length(zcols(s))

"""
    xdim(data::Data) -> Int

Get the number of covariate variables.
"""
xdim(s::Data) = length(xcols(s))

"""
    Z(data::Data) -> DataFrame

Extract all instrument columns as a DataFrame.
"""
Z(s::Data) = s.df[!, zcols(s)]

"""
    X(data::Data) -> DataFrame

Extract all covariate columns as a DataFrame.
"""
X(s::Data) = s.df[!, xcols(s)]
export Data, p, q, zcols, xcols, Z, X

"""
    fish_data() -> Data

Load the fish market dataset used in the simultaneity analysis.

Returns a `Data` struct with:
- `p`: prices
- `q`: quantities  
- `z`: weather instrument (stormy indicator)

This is the classic fish market example where weather affects supply but not demand.
"""
function fish_data()
  fp = joinpath(fplocal(), "data", "fishdata.csv")
  df = CSV.read(fp, DataFrame)
  df = select(df, [:price => :p, :qty => :q, :stormy => :z])
  return Data(df)
end
export fish_data


"""
    retail_data(; raw = false) -> Data

Load the retail sales tax dataset and construct a `Data` object with residualized
(price, tax-exclusive price, quantity and tax) variables. Used in the application.

For each of these four variables, we subtract the within-`region_by_module_by_time`
group mean to obtain:
- `q`: residualized `DL.ln_quantity3`
- `p`: residualized `DL.ln_cpricei2`
- `exp`: residualized `DL.ln_pricei2`
- `z`: residualized `DL.ln_sales_tax`

With `raw = true`, keep all columns of the file.
"""
function retail_data(; raw::Bool = false)
  fp = joinpath(fplocal(), "data", "all_pi_county_level.csv")
  df = CSV.read(fp, DataFrame)

  required = [
    "DL.ln_quantity3",
    "DL.ln_cpricei2",
    "DL.ln_pricei2",
    "DL.ln_sales_tax",
    "region_by_module_by_time",
    "fips_state",
    "fips_county",
    "module_by_state",
    "product_module_code",
  ]
  missing = setdiff(required, names(df))
  msg = "Missing required columns: " * join(missing, ", ")
  @assert isempty(missing) msg

  transform!(
    df,
    [:fips_state, :fips_county, :product_module_code] =>
      ByRow(
        (s, c, m) -> begin
          cty = string(
            lpad(string(Int(s)), 2, '0'),
            lpad(string(Int(c)), 3, '0'),
          )
          (; county = cty, module_by_county = string(m, "_", cty))
        end,
      ) => AsTable,
  )

  gdf = groupby(df, "region_by_module_by_time")

  name_pairs = [
    ("DL.ln_quantity3", :q),
    ("DL.ln_cpricei2", :p),
    ("DL.ln_pricei2", :exp),
    ("DL.ln_sales_tax", :z),
  ]

  transform_args = map(name_pairs) do (old, new)
    old => (v -> v .- mean(v)) => new
  end

  df_resid = transform(gdf, transform_args...)

  df_final = raw ? df_resid : select(
    df_resid,
    [
      :p,
      :q,
      :exp,
      :z,
      :county,
      :fips_state,
      :module_by_county,
      :module_by_state,
      :product_module_code,
      :region_by_module_by_time,
    ],
  )

  return Data(df_final)
end
export retail_data