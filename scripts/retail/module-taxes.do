* Apply module exemptions and compute sales-weighted store tax rates.
use "policy/Module_exemptions_by_state.dta", clear
rename fips_state_code fips_state
keep fips_state product_group_code product_module_code taxable
save "rates/exemptions.dta", replace
global taxdata "rates"
global output "rates"
forvalues yr = 2008(1)2014 {
    foreach part in "partI" "partII" "partIII" "partIV" "partV" "partVI" {
        use monthly/`yr'_monthly_master_file_`part'.dta, clear
        keep year month store_code_uc product_group_code product_module_code sales
        gen quarter = .
        replace quarter = 1 if month == 1 | month == 2 | month == 3
        replace quarter = 2 if month == 4 | month == 5 | month == 6
        replace quarter = 3 if month == 7 | month == 8 | month == 9
        replace quarter = 4 if month == 10 | month == 11 | month == 12
        gsort store_code_uc
        fmerge m:1 store_code_uc using maps/stores_`yr'.dta, keepusing(fips_state_code fips_county_code)
        keep if _merge == 3
        drop _merge
        rename fips_state_code fips_state
        rename fips_county_code fips_county
        replace fips_county = 59 if fips_state == 51 & fips_county == 13
        gsort fips_state fips_county year month
        fmerge m:1 fips_state fips_county year month using $taxdata/county_monthly_tax_rates.dta, keepusing(sales_tax)
        keep if _merge == 3
        drop _merge
        gsort fips_state product_group_code product_module_code
        fmerge m:1 fips_state product_group_code product_module_code using rates/exemptions.dta, keepusing(taxable)
        keep if _merge == 3
        drop _merge
        replace sales_tax = 0.02 if taxable == 2 & fips_state == 5 & year <= 2010
        replace taxable = 1 if taxable == 2 & fips_state == 5 & year <= 2010
        replace sales_tax = 0.015 if taxable == 2 & fips_state == 5 & year >= 2011
        replace taxable = 1 if taxable == 2 & fips_state == 5 & year >= 2011
        replace taxable = 0 if taxable == 2 & fips_state == 8 & (year <= 2009 | (year == 2010 & month <= 4))
        replace taxable = 1 if taxable == 2 & fips_state == 8 & (year >= 2011 | (year == 2010 & month >= 5))
        replace sales_tax = 0.01 if taxable == 2 & fips_state == 17
        replace taxable = 1 if taxable == 2 & fips_state == 17
        replace sales_tax = 0.01 if taxable == 3 & fips_state == 17 & (year == 2008 | (year == 2009 & month <= 8))
        replace taxable = 1 if taxable == 3 & fips_state == 17 & (year == 2008 | (year == 2009 & month <= 8))
        replace taxable = 1 if taxable == 3 & fips_state == 17 & (year >= 2010 | (year == 2009 & month >= 9))
        replace taxable = 0 if taxable == 2 & fips_state == 23 & (year <= 2012 | (year == 2013 & month <= 9))
        replace taxable = 1 if taxable == 2 & fips_state == 23 & (year >= 2014 | (year == 2013 & month >= 10))
        replace sales_tax = 0.01225 if taxable == 2 & fips_state == 29
        replace taxable = 1 if taxable == 2 & fips_state == 29
        replace sales_tax = 0.02 if taxable == 2 & fips_state == 37
        replace taxable = 1 if taxable == 2 & fips_state == 37
        replace taxable = 0 if taxable == 2 & fips_state == 44 & (year <= 2010 | (year == 2011 & month <= 9))
        replace taxable = 1 if taxable == 2 & fips_state == 44 & (year >= 2012 | (year == 2011 & month >= 10))
        replace sales_tax = 0.0525 if taxable == 2 & fips_state == 47 & (year <= 2012 | (year == 2013 & month <= 6))
        replace taxable = 1 if taxable == 2 & fips_state == 47 & (year <= 2012 | (year == 2013 & month <= 6))
        replace sales_tax = 0.05 if taxable == 2 & fips_state == 47 & (year >= 2014 | (year == 2013 & month >= 7))
        replace taxable = 1 if taxable == 2 & fips_state == 47 & (year >= 2014 | (year == 2013 & month >= 7))
        replace sales_tax = 0.03 if taxable == 2 & fips_state == 49
        replace taxable = 1 if taxable == 2 & fips_state == 49
        replace sales_tax = 0.015 if taxable == 2 & fips_state == 51
        replace taxable = 1 if taxable == 2 & fips_state == 51
        replace taxable = 0 if taxable == 2 & fips_state == 53 & (year <= 2009 | (year == 2010 & (month <= 5 | month == 12)) | year >= 2011)
        replace taxable = 1 if taxable == 2 & fips_state == 53 & (year == 2010 & ( month >= 6 & month <= 11))
        replace sales_tax = 0.04 if taxable == 2 & fips_state == 54 & (year == 2008 & month <= 6)
        replace taxable = 1 if taxable == 2 & fips_state == 54 & (year == 2008 & month <= 6)
        replace sales_tax = 0.03 if taxable == 2 & fips_state == 54 & ((year == 2008 & month >= 7) | (year >= 2009 & year <= 2011))
        replace taxable = 1 if taxable == 2 & fips_state == 54 & ((year == 2008 & month >= 7) | (year >= 2009 & year <= 2011))
        replace sales_tax = 0.02 if taxable == 2 & fips_state == 54 & (year == 2012 & month <= 6)
        replace taxable = 1 if taxable == 2 & fips_state == 54 & (year == 2012 & month <= 6)
        replace sales_tax = 0.01 if taxable == 2 & fips_state == 54 & ((year == 2012 & month >= 7) | (year == 2013 & month <= 6))
        replace taxable = 1 if taxable == 2 & fips_state == 54 & ((year == 2012 & month >= 7) | (year == 2013 & month <= 6))
        replace taxable = 0 if taxable == 2 & fips_state == 54 & ((year == 2013 & month >= 7) | year >= 2014)
        replace sales_tax = sales_tax*taxable
        gsort product_group_code product_module_code store_code_uc year quarter
        replace sales_tax = 1+sales_tax
        collapse (mean) sales_tax [aw = sales], by(product_group_code product_module_code store_code_uc year quarter)
        if ("`part'" == "partI") {
            gsort product_group_code product_module_code store_code_uc year quarter
            save "$output/Sales_weighted_tax_rate_year_`yr'.dta", replace
        }
        else {
            append using "$output/Sales_weighted_tax_rate_year_`yr'.dta"
            gsort product_group_code product_module_code store_code_uc year quarter
            save "$output/Sales_weighted_tax_rate_year_`yr'.dta", replace
        }
    }
}
clear
use "$output/Sales_weighted_tax_rate_year_2008.dta"
keep if quarter == 1
drop quarter
replace year = 2006
gsort product_group_code product_module_code store_code_uc year
save "$output/Sales_weighted_tax_rate_year_2006.dta", replace
replace year = 2007
save "$output/Sales_weighted_tax_rate_year_2007.dta", replace
clear
use "$output/Sales_weighted_tax_rate_year_2014.dta"
keep if quarter == 4
drop quarter
replace year = 2015
gsort product_group_code product_module_code store_code_uc year
save "$output/Sales_weighted_tax_rate_year_2015.dta", replace
replace year = 2016
save "$output/Sales_weighted_tax_rate_year_2016.dta", replace
clear
forvalues yr = 2006/2016 {
    use "rates/Sales_weighted_tax_rate_year_`yr'.dta", clear
    do "code/split-tax-year.do" `yr'
}
