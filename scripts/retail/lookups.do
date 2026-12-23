args codes
import delimited using "inputs/nielsen/products.tsv", delimiters(tab) varnames(1) asdouble clear
local fields upc upc_ver_uc product_module_code product_group_code multi size1_amount
keep `fields'
order `fields'
foreach field of local fields {
    capture confirm numeric variable `field'
    if _rc destring `field', replace force
}
isid upc upc_ver_uc, sort
preserve
keep upc upc_ver_uc multi size1_amount
save "maps/module_brand.dta", replace
restore
sort product_group_code product_module_code upc upc_ver_uc
tempfile ordered
save "`ordered'"
generate long position = _n
collapse (min) first=position (max) last=position, by(product_group_code product_module_code)
foreach code of local codes {
    local g = substr("`code'", 1, 4)
    local m = substr("`code'", 6, 4)
    quietly summarize first if product_group_code==`g' & product_module_code==`m', meanonly
    if r(N)!=1 error 459
    local lo = r(min)
    quietly summarize last if product_group_code==`g' & product_module_code==`m', meanonly
    local hi = r(max)
    preserve
    use in `lo'/`hi' using "`ordered'", clear
    assert product_group_code==`g' & product_module_code==`m'
    keep upc upc_ver_uc multi size1_amount
    isid upc upc_ver_uc, sort
    save "maps/module_brand_by_module/module_brand_group_`g'_module_`m'.dta", replace
    restore
}
forvalues year = 2006/2016 {
    local annual "inputs/nielsen/`year'/Annual_Files"
    import delimited using "`annual'/rms_versions_`year'.tsv", delimiters(tab) varnames(1) asdouble clear
    keep upc upc_ver_uc
    order upc upc_ver_uc
    isid upc, sort
    save "maps/upc_version_`year'.dta", replace
    import delimited using "`annual'/stores_`year'.tsv", delimiters(tab) varnames(1) asdouble clear
    keep store_code_uc fips_state_code fips_county_code channel_code
    order store_code_uc fips_state_code fips_county_code channel_code
    isid store_code_uc, sort
    save "maps/stores_`year'.dta", replace
}
