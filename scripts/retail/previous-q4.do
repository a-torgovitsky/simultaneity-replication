* Construct the preceding fourth-quarter index using the next year’s support.
args group module year
keep store_code_uc upc week_end units prmult price
gen sales = (price/prmult)*units
replace week_end = (week_end - `year'*10000)/100
gen month = int(week_end)
gen quarter = 4 if month == 10 | month == 11 | month == 12
keep if quarter == 4
drop month
gen counter = 1
gcollapse (sum) sales units counter, by(store_code_uc upc quarter)
egen nweeks = max(counter)
drop counter
gsort upc
fmerge m:1 upc using "$output/upc_version_`year'.dta", keepusing(upc_ver_uc)
keep if _merge == 3
drop _merge
gsort upc upc_ver_uc
fmerge m:1 upc upc_ver_uc using "$brand/module_brand_group_`group'_module_`module'.dta", keepusing(size1_amount multi)
keep if _merge == 3
drop _merge
gen quantity = units*size1_amount*multi
gsort store_code_uc upc
rename sales qsales
rename quantity qquantity
drop upc_ver_uc
local nextyear = `year' + 1
fmerge 1:1 store_code_uc upc using "$temporary/list_yearly_`group'_`module'_`nextyear'.dta"
keep if _merge == 3 & all`nextyear' == 1
drop _merge all`nextyear'
gsort store_code_uc upc
fmerge 1:1 store_code_uc upc using "$temporary/yearly_weights_`group'_`module'_`year'.dta"
keep if _merge == 3
drop _merge
replace quantity = quantity/52
replace qsales = qsales/nweeks
replace qquantity = qquantity/nweeks
gen qprice = qsales/qquantity
replace qprice = qprice*quantity
replace qquantity = qquantity*price
collapse (sum) qprice qquantity, by(store_code_uc quarter)
gen year = `year'
gen product_group_code = `group'
gen product_module_code = `module'
if (`year' == 2006) {
    gen base = 2006
    sort store_code_uc year quarter
    save "$temporary/Indices_group_`group'_module_`module'_current_base_Q4.dta", replace
    di " Group `group' - module `module' - year `year' saved"
}
else {
    gen base = `year'
    sort store_code_uc year quarter
    append using "$temporary/Indices_group_`group'_module_`module'_current_base_Q4.dta"
    save "$temporary/Indices_group_`group'_module_`module'_current_base_Q4.dta", replace
}
