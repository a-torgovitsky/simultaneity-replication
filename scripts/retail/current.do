* Construct the current-year index on products with common support.
args group module year
keep store_code_uc upc week_end units prmult price
gen sales = (price/prmult)*units
replace week_end = (week_end - `year'*10000)/100
gen month = int(week_end)
gcollapse (sum) sales units, by(store_code_uc upc month week_end)
gen quarter = .
replace quarter = 1 if month == 1 | month == 2 | month == 3
replace quarter = 2 if month == 4 | month == 5 | month == 6
replace quarter = 3 if month == 7 | month == 8 | month == 9
replace quarter = 4 if month == 10 | month == 11 | month == 12
gen counter = 1
gcollapse (sum) sales units counter, by(store_code_uc upc quarter)
egen nweeks = max(counter), by(quarter)
drop counter
gen counter = 1
egen nquarters = total(counter), by(store_code_uc upc)
keep if nquarters == 4
if (`year' != 2006) {
    local base = `year' - 1
    gsort store_code_uc upc
    fmerge m:1 store_code_uc upc using "$temporary/list_yearly_`group'_`module'_`base'.dta"
    keep if _merge == 3
    drop _merge all`base'
}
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
drop units size1_amount multi upc_ver_uc
if (`year' == 2006) {
    fmerge m:1 store_code_uc upc using "$temporary/yearly_weights_`group'_`module'_2006.dta"
}
else {
    local base = `year' - 1
    fmerge m:1 store_code_uc upc using "$temporary/yearly_weights_`group'_`module'_`base'.dta"
}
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
    save "$temporary/Indices_group_`group'_module_`module'.dta", replace
    di " Group `group' - module `module' - year `year' saved"
}
else {
    gen base = `year' - 1
    sort store_code_uc year quarter
    append using "$temporary/Indices_group_`group'_module_`module'.dta"
    save "$temporary/Indices_group_`group'_module_`module'.dta", replace
}
