* Chain quarterly indices over the ordered modules in each food or nonfood phase.
args branch codes
if !inlist("`branch'", "food", "nonfood") error 198
local first = cond("`branch'" == "food", 1272, 7003)
local panel "Data/Nielsen/Price_quantity_indices_`branch'.dta"
global temporary "primary"
foreach code of local codes {
    local group = substr("`code'", 1, 4)
    local module = substr("`code'", 6, 9)
    use "$temporary/Indices_group_`group'_module_`module'.dta", clear
    gen cbase = 0
    append using "$temporary/Indices_group_`group'_module_`module'_current_base_Q4.dta"
    replace cbase = 1 if cbase == .
    * The endpoint years use a single tax rate per store and module.
    gen tax = .
    forvalues yr = 2006(1)2007 {
        gsort product_group_code product_module_code store_code_uc year
        fmerge m:1 product_group_code product_module_code store_code_uc year using "$temporary/tax_by_module_by_year/Sales_wtd_tx_rt_group_`group'_module_`module'_year_`yr'.dta"
        drop if _merge == 2
        replace tax = sales_tax if _merge == 3
        drop _merge sales_tax
    }
    forvalues yr = 2008(1)2014 {
        gsort product_group_code product_module_code store_code_uc year quarter
        fmerge m:1 product_group_code product_module_code store_code_uc year quarter using "$temporary/tax_by_module_by_year/Sales_wtd_tx_rt_group_`group'_module_`module'_year_`yr'.dta"
        drop if _merge == 2
        replace tax = sales_tax if _merge == 3
        drop _merge sales_tax
    }
    forvalues yr = 2015(1)2016 {
        gsort product_group_code product_module_code store_code_uc year
        fmerge m:1 product_group_code product_module_code store_code_uc year using "$temporary/tax_by_module_by_year/Sales_wtd_tx_rt_group_`group'_module_`module'_year_`yr'.dta"
        drop if _merge == 2
        replace tax = sales_tax if _merge == 3
        drop _merge sales_tax
    }
    rename tax sales_tax
    drop if sales_tax == .
    * Tax coverage determines eligibility. The semester program constructs
    * consumer prices using the sales-weighted tax rate.
    * Preceding fourth quarters link consecutive annual bases.
    gsort store_code_uc base year quarter cbase
    bysort store_code_uc base: gen pindex = qprice/qprice[_n-1] if _n != 1
    bysort store_code_uc base: gen qindex = qquantity/qquantity[_n-1] if _n != 1
    keep store_code_uc quarter year product_module_code pindex qindex cbase
    keep if cbase == 0
    replace pindex = 1 if year == 2006 & quarter == 1
    replace qindex = 1 if year == 2006 & quarter == 1
    drop cbase
    gsort store_code_uc year quarter
    bysort store_code_uc: gen totobs = _N
    sum totobs, meanonly
    local maxobs = r(max)
    gen pricei = .
    gen quantityi = .
    bysort store_code_uc: replace pricei = 1 if _n==1
    bysort store_code_uc: replace quantityi = 1 if _n == 1
    forvalues i=2(1)`maxobs' {
        bysort store_code_uc: replace pricei = pindex*pricei[_n-1] if _n == `i'
        bysort store_code_uc: replace quantityi = qindex*quantityi[_n-1] if _n == `i'
    }
    keep product_module_code store_code_uc year quarter pricei quantityi
    gsort store_code_uc year quarter
    * Only the first module initializes the file. Later phases append to it.
    if (`module' != `first') {
        append using "`panel'"
    }
    save "`panel'", replace
    di "Group `group' - module `module' saved"
}
