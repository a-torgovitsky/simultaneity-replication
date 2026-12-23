* Aggregate monthly ONESOURCE rates with Census population weights.
global delivery "inputs"
global taxdata "inputs/Tax_data"
global data "rates"
global output "rates"
foreach yr in "14" "13" "12" "11" "10" {
    foreach mth in "12" "11" "10" "09" "08" "07" "06" "05" "04" "03" "02" "01" {
        import delimited "$taxdata/20`yr'/`mth'`yr' AS_completeplus/AS_complete+.txt", encoding(ISO-8859-1) clear
        di "Zipcode X city X county: year is `yr' and month is `mth'"
        capture confirm string variable fips_state
        if !_rc {
            destring fips_state, replace force
        }
        capture confirm string variable zip_code
        if !_rc {
            destring zip_code, replace force
        }
        capture confirm string variable fips_county
        if !_rc {
            destring fips_county, replace force
        }
        capture confirm string variable fips_city
        if !_rc {
            destring fips_city, replace force
        }
        bysort zip_code fips_state fips_county fips_city: egen tot_tax_max = max(total_sales_tax)
        bysort zip_code fips_state fips_county fips_city: egen state_tax_max = max(state_sales_tax)
        bysort zip_code fips_state fips_county fips_city: egen county_tax_max = max(county_sales_tax)
        keep fips_state fips_county fips_city zip_code tot_tax_max state_tax_max county_tax_max
        duplicates drop zip_code fips_state fips_county fips_city, force
        gen year = "20`yr'"
        gen month = "`mth'"
        sort fips_state fips_county fips_city zip_code
        if(`yr' == 14 & `mth' == 12) {
            save "$output/zipXcountyXcity_panel_tax_rates.dta", replace
        }
        else {
            append using "$output/zipXcountyXcity_panel_tax_rates.dta"
            save "$output/zipXcountyXcity_panel_tax_rates.dta", replace
        }
    }
}
foreach yr in "09" "08" {
    foreach mth in "12" "11" "10" "09" "08" "07" "06" "05" "04" "03" "02" "01" {
        import delimited "$taxdata/`mth'`yr' AS_completeplus/AS_complete+.txt", encoding(ISO-8859-1) clear
        di "Zipcode X geocode_long -level: year is `yr' and month is `mth'"
        capture confirm string variable fips_state
        if !_rc {
            destring fips_state, replace force
        }
        capture confirm string variable zip_code
        if !_rc {
            destring zip_code, replace force
        }
        capture confirm string variable fips_county
        if !_rc {
            destring fips_county, replace force
        }
        capture confirm string variable fips_city
        if !_rc {
            destring fips_city, replace force
        }
        bysort zip_code fips_state fips_county fips_city: egen tot_tax_max = max(total_sales_tax)
        bysort zip_code fips_state fips_county fips_city: egen state_tax_max = max(state_sales_tax)
        bysort zip_code fips_state fips_county fips_city: egen county_tax_max = max(county_sales_tax)
        keep fips_state fips_county fips_city zip_code tot_tax_max state_tax_max county_tax_max
        duplicates drop zip_code fips_state fips_county fips_city, force
        gen year = "20`yr'"
        gen month = "`mth'"
        sort fips_state fips_county fips_city zip_code
        append using "$output/zipXcountyXcity_panel_tax_rates.dta"
        save "$output/zipXcountyXcity_panel_tax_rates.dta", replace
    }
}
use fips_city using "rates/zipXcountyXcity_panel_tax_rates.dta", clear
duplicates drop
tempfile cities
save "`cities'"
import delimited using "rates/population.csv", varnames(1) asdouble clear
merge m:1 fips_city using "`cities'", keep(master match)
replace fips_city = 0 if _merge == 1
drop _merge
collapse (sum) population, by(fips_state fips_county fips_city zip3 zip_code)
sort fips_state fips_county zip_code fips_city
save "$data/Geography crosswalks/population_crosswalks.dta", replace
use "$data/zipXcountyXcity_panel_tax_rates.dta", clear
destring year month, replace
gsort fips_state fips_county zip_code fips_city
fmerge m:1 fips_state fips_county zip_code fips_city using "$data/Geography crosswalks/population_crosswalks.dta"
drop if fips_state == 2 | fips_state == 15 | fips_state > 56
keep if _merge == 3
drop _merge
preserve
collapse (sum) population, by(fips_state fips_county zip3 year month)
drop if year == .
drop if month == .
gen time = (year - 2008)*12 + month
bysort fips_state fips_county zip3: egen min_time = min(time)
keep if time == min_time
keep fips_state fips_county zip3 population
sort fips_state fips_county zip3
save "$data/Zip3XCounty_population.dta", replace
restore
collapse (mean) tot_tax_max state_tax_max county_tax_max [aw = population], by(fips_state fips_county zip3 year month)
rename tot_tax_max sales_tax
rename state_tax_max state_tax
rename county_tax_max county_tax
label var sales_tax "Total Sales Tax Rate (avg)"
label var state_tax "State Sales Tax Rate (avg)"
label var county_tax "County Sales Tax Rate (avg)"
drop if year == .
drop if month == .
sort fips_state fips_county zip3 year month
save "$data/actual_monthly_tax_rates.dta", replace
clear all
set more off
use "rates/actual_monthly_tax_rates.dta", clear
sort fips_state fips_county zip3
merge m:1 fips_state fips_county zip3 using "rates/Zip3XCounty_population.dta"
keep if _merge == 3
drop _merge
* Keep the county component until the original 84-month coverage check.
collapse (mean) avg_sales=sales_tax avg_state=state_tax (median) med_county=county_tax [aw=population], by(fips_state fips_county year month)
bysort fips_state fips_county: egen n_obs=count(med_county)
keep if n_obs==84
drop n_obs
sort year month fips_state fips_county
keep fips_state fips_county year month avg_sales avg_state
rename (avg_sales avg_state) (sales_tax state_tax)
order fips_state fips_county year month sales_tax state_tax
isid fips_state fips_county year month, sort
save "rates/county_monthly_tax_rates.dta", replace
export delimited using "rates/county_monthly_tax_rates.csv", replace
