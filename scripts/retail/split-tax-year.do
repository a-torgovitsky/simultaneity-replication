args year
* Preserve the row order of each module in the annual tax file.
local annual "rates/Sales_weighted_tax_rate_year_`year'.dta"
generate long position = _n
collapse (min) first=position (max) last=position (count) n=position, by(product_group_code product_module_code)
assert last-first+1 == n
foreach code of global primary_modules {
    local g = substr("`code'",1,4)
    local m = substr("`code'",6,4)
    quietly summarize first if product_group_code==`g' & product_module_code==`m', meanonly
    local lo = r(min)
    quietly summarize last if product_group_code==`g' & product_module_code==`m', meanonly
    local hi = r(max)
    preserve
    if missing(`lo') {
        use in 1/1 using "`annual'", clear
        keep if 0
    }
    else {
        use in `lo'/`hi' using "`annual'", clear
        assert product_group_code==`g' & product_module_code==`m'
    }
    save "primary/tax_by_module_by_year/Sales_wtd_tx_rt_group_`g'_module_`m'_year_`year'.dta", replace
    restore
}
