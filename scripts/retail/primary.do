args group module branch
global output "maps"
global brand "maps/module_brand_by_module"
global temporary "scratch/`group'M`module'"
forvalues year = 2006/2016 {
    local slot = mod(`year', 2)
    local weekly "$temporary/weekly-`slot'.dta"
    import delimited "inputs/nielsen/`year'/Movement_Files/`group'_`year'/`module'_`year'.tsv", asdouble clear
    keep store_code_uc upc week_end units prmult price
    save "`weekly'", replace
    do code/support.do `group' `module' `year'
    if `year' < 2016 {
        use "`weekly'", clear
        do code/weights-`branch'.do `group' `module' `year'
    }
    use "`weekly'", clear
    do code/current.do `group' `module' `year'
    if `year' > 2006 {
        local previous = `year' - 1
        local previous_slot = mod(`previous', 2)
        use "$temporary/weekly-`previous_slot'.dta", clear
        do code/previous-q4.do `group' `module' `previous'
        erase "$temporary/list_yearly_`group'_`module'_`previous'.dta"
        erase "$temporary/yearly_weights_`group'_`module'_`previous'.dta"
    }
}
