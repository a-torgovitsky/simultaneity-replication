* Identify products sold throughout the year at each store.
args group module year
keep store_code_uc upc week_end
replace week_end = (week_end - `year'*10000)/100
gen month = int(week_end)
gen quarter = .
replace quarter = 1 if month == 1 | month == 2 | month == 3
replace quarter = 2 if month == 4 | month == 5 | month == 6
replace quarter = 3 if month == 7 | month == 8 | month == 9
replace quarter = 4 if month == 10 | month == 11 | month == 12
* Each observed quarter contributes one, regardless of the number of weeks.
gen byte observed = 1
gcollapse (max) observed, by(store_code_uc upc quarter)
egen nquarters = total(observed), by(store_code_uc upc)
keep if quarter == 4
keep store_code_uc upc nquarters
gen all`year' = (nquarters == 4)
drop nquarters
gsort store_code_uc upc
save "$temporary/list_yearly_`group'_`module'_`year'.dta", replace
