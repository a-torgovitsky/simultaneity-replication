* Aggregate weekly UPC sales to store-months.
args year group module
global output "maps"
import delimited "inputs/nielsen/`year'/Movement_Files/`group'_`year'/`module'_`year'.tsv", asdouble clear
keep store_code_uc upc week_end units prmult price
gen sales = (price/prmult)*units
replace week_end = (week_end - `year'*10000)/100
gen month = int(week_end)
gsort upc
fmerge m:1 upc using "$output/upc_version_`year'.dta", keepusing(upc_ver_uc)
keep if _merge == 3
drop _merge
* Match the product master even though the sales sum needs no size adjustment.
gsort upc upc_ver_uc
fmerge m:1 upc upc_ver_uc using "$output/module_brand.dta", keepusing(size1_amount multi)
keep if _merge == 3
drop _merge
gcollapse (sum) sales, by(store_code_uc upc month week_end)
gen counter = 1
gcollapse (sum) sales counter, by(store_code_uc upc month)
gcollapse (sum) sales (max) counter, by(store_code_uc month)
egen nweeks = max(counter), by(month)
drop counter
gen year = `year'
gen product_group_code = `group'
gen product_module_code = `module'
replace sales = sales/nweeks
label var sales "Average Weekly Sales"
gsort store_code_uc month
save "blocks/`year'-`group'M`module'.dta", replace
