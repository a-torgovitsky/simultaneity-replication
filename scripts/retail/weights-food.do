* Normalize weekly quantities before calculating the annual food weights.
args group module year
keep store_code_uc upc week_end units prmult price
gen sales = (price/prmult)*units
gsort upc
fmerge m:1 upc using "$output/upc_version_`year'.dta", keepusing(upc_ver_uc)
keep if _merge == 3
drop _merge
gsort upc upc_ver_uc
fmerge m:1 upc upc_ver_uc using "$output/module_brand.dta", keepusing(size1_amount multi)
keep if _merge == 3
drop _merge
gen quantity = units*size1_amount*multi
gcollapse (sum) sales quantity, by(store_code_uc upc upc_ver_uc)
gen price = sales/quantity
gsort store_code_uc upc upc_ver_uc
keep store_code_uc upc quantity price
save "$temporary/yearly_weights_`group'_`module'_`year'.dta", replace
