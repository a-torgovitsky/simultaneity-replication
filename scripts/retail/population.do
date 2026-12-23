* Form population weights from the 2010 Census block-to-place and block-to-ZCTA crosswalks.
args delivery work output
global delivery "`delivery'"
global data "`work'"
clear all
forvalues i = 1(1)17 {
    import delimited "$delivery/Geography crosswalks/block_to_city_pop2010_`i'.csv", varnames(1) encoding(ISO-8859-1) clear
    drop if _n == 1
    gen tract2 = subinstr(tract, ".", "",1)
    gen w_geocode = county + tract2 + block
    drop tract2
    rename state fips_state
    rename placefp14 fips_city
    rename county fips_county
    destring fips_state, replace
    destring fips_city, replace
    sort fips_state fips_city
    destring pop10, replace
    rename pop10 population
    keep fips_county fips_state fips_city population w_geocode
    save "$data/Geography crosswalks/block_to_city_pop2010_`i'.dta", replace
}
use "$data/Geography crosswalks/block_to_city_pop2010_1.dta", clear
forvalues i = 2(1)17 {
    append using "$data/Geography crosswalks/block_to_city_pop2010_`i'.dta"
}
gsort w_geocode
save "$data/Geography crosswalks/block_to_city_pop2010_all.dta", replace
clear all
forvalues i = 1(1)17 {
    import delimited "$delivery/Geography crosswalks/block_to_zip_pop2010_`i'.csv", varnames(1) encoding(ISO-8859-1) clear
    drop if _n == 1
    gen tract2 = subinstr(tract, ".", "",1)
    gen w_geocode = county + tract2 + block
    drop tract2
    rename zcta5 zip_code
    keep w_geocode zip_code
    save "$data/Geography crosswalks/block_to_zip_pop2010_`i'.dta", replace
}
use "$data/Geography crosswalks/block_to_zip_pop2010_1.dta", clear
forvalues i = 2(1)17 {
    append using "$data/Geography crosswalks/block_to_zip_pop2010_`i'.dta"
}
gsort w_geocode
save "$data/Geography crosswalks/block_to_zip_pop2010_all.dta", replace
merge 1:1 w_geocode using "$data/Geography crosswalks/block_to_city_pop2010_all.dta"
keep if _merge == 3
drop _merge
collapse (sum) population, by(fips_state fips_county fips_city zip_code)
replace fips_county = substr(fips_county, 3, 5)
gen zip3 = substr(zip_code, 1, 3)
destring fips_county zip_code zip3, replace
replace fips_city = 0 if fips_city == 99999
order fips_state fips_county fips_city zip3 zip_code population
export delimited using "`output'", replace
