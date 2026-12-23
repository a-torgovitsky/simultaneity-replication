# Reproduce the exhibits in the paper and appendices into output/.
#
#   make            install dependencies, then run every task
#   make fish       only the fish market tasks, which need no licensed data
#   make retail     only the sales tax tasks, which need the licensed retail data
#   make <task>     run one task (see TASKS below)
#   make deps       only check versions, install dependencies and check Gurobi
#                   and the fonts
#   make -j 4       run up to four tasks at once
#
# A task is skipped if all the exhibits it writes already exist; delete one to
# rerun it.
# Each task's full console output is saved to output/logs/<task>.log.

SHELL := /bin/bash
.DELETE_ON_ERROR:

OUT := output
LOGS := $(OUT)/logs
STAMPS := .make
JULIA_VERSION := 1.12.5
R_VERSION := 4.5.3
JULIA_BIN ?= julia
JULIA := $(JULIA_BIN) --project=.
CONDA ?= conda
CONDA_ENV := .conda-env

PYTHON ?= $(CONDA_ENV)/bin/python
PYTHON_ENV := $(if $(filter $(CONDA_ENV)/bin/python,$(PYTHON)),$(CONDA_ENV))
RETAIL_R_ENV := $(if $(RETAIL_RSCRIPT),,$(STAMPS)/R)
RAW ?= data/raw
WORK ?= data/retail-work
STATA ?= stata-mp
RETAIL_JOBS ?= 1
COUNTY_PANEL := data/all_pi_county_level.csv

FISH_TASKS := fishnpasd fishad fishas fishdwl fishweights fishsmooth
RETAIL_TASKS := retaildata retailsummary retailest retailexhibits
TASKS := $(FISH_TASKS) $(RETAIL_TASKS)

.PHONY: all fish retail deps versions julia-version r-version latex gurobi fonts $(TASKS)

all: fish retail
fish: $(FISH_TASKS)
retail: $(RETAIL_TASKS)

# ── Dependencies ─────────────────────────────────────────────────────────────

CORE_DEPS := versions $(STAMPS)/julia $(STAMPS)/R gurobi fonts

deps: $(CORE_DEPS) $(CONDA_ENV)

# R is called as Rscript from the Julia code, so the right one must be first on
# the PATH. Julia can be any binary, e.g. make JULIA_BIN="julia +1.12.5".
versions: julia-version r-version
julia-version:
	@$(JULIA_BIN) -e 'VERSION == v"$(JULIA_VERSION)" || (println(stderr, "Julia $(JULIA_VERSION) is required but found $$VERSION; install it and set JULIA_BIN"); exit(1))'
r-version:
	@Rscript -e 'if (getRversion() != "$(R_VERSION)") message("Warning: the paper used R $(R_VERSION) but found ", getRversion())'

# Only Tables 1, 2, SA.3 and SA.4 call pdflatex, to preview their tables.
latex:
	@command -v pdflatex > /dev/null || { echo "pdflatex is required but was not found"; exit 1; }

$(STAMPS)/julia: Project.toml Manifest.toml | julia-version
	$(JULIA) -e 'using Pkg; Pkg.instantiate(); Pkg.precompile()'
	mkdir -p $(STAMPS) && touch $@

$(STAMPS)/R: renv.lock | r-version
	Rscript -e 'renv::restore(prompt = FALSE)'
	mkdir -p $(STAMPS) && touch $@

$(CONDA_ENV): environment.yml requirements-lock.txt pyproject.toml
	rm -rf $@
	$(CONDA) env create -p $@ -f environment.yml
	touch $@

gurobi: $(STAMPS)/julia
	$(JULIA) -e 'using Gurobi; Gurobi.Env()'

# The fish market figures are set in Roboto. Without it, R silently draws them
# in another font. To match the paper exactly, install Roboto v3.015, the static
# fonts in unhinted/static/ of
# https://github.com/googlefonts/roboto-3-classic/releases/download/v3.015/Roboto_v3.015.zip
#   macOS:  copy the .ttf files to ~/Library/Fonts
#   Ubuntu: copy the .ttf files to ~/.local/share/fonts, then run fc-cache -f
fonts: $(STAMPS)/R
	@Rscript -e 'systemfonts::reset_font_cache(); if (!"Roboto" %in% systemfonts::system_fonts()$$family) message("Warning: the Roboto font was not found, so the fish plots will use another font; see the Makefile")'

# ── Tasks ────────────────────────────────────────────────────────────────────

fishnpasd: $(OUT)/fishnpasd.tex                                    # Table 1
fishad: $(OUT)/fishad.pdf                                          # Figure 7
fishas: $(OUT)/fishas.pdf                                          # Figure 9
fishdwl: $(OUT)/fishdwl.pdf                                        # Figure 10
fishweights: $(OUT)/fishweights.pdf                                # Figure 12
fishsmooth: $(OUT)/fishsmooth.pdf $(OUT)/fishsmooth-each.pdf       # Figures 13 and SA.15
retaildata: $(COUNTY_PANEL)                                        # Retail analysis data
retailsummary: $(OUT)/summary_stats.tex $(OUT)/retail_rfcoeff.tex  # Tables SA.3 and SA.4
retailest: $(OUT)/retail_opt_kappa.csv                             # results for Table 2 and Figure 14
retailexhibits: $(OUT)/retail_opt_kappa.tex \
                $(OUT)/retail_opt_kappa_welfare_bc_l2.pdf          # Table 2 and Figure 14

# make 3.81 (the macOS default) ignores .SHELLFLAGS, so pipefail is set here.
# Without it a failed task would look like a success, because tee exits 0.
define run_task
mkdir -p $(LOGS)
set -o pipefail; $(JULIA) scripts/replicate.jl $(1) $(OUT) 2>&1 | tee $(LOGS)/$(1).log
endef

$(OUT)/fishnpasd.tex: | $(CORE_DEPS) latex
	$(call run_task,fishnpasd)
$(OUT)/fishad.pdf: | $(CORE_DEPS)
	$(call run_task,fishad)
$(OUT)/fishas.pdf: | $(CORE_DEPS)
	$(call run_task,fishas)
$(OUT)/fishdwl.pdf: | $(CORE_DEPS)
	$(call run_task,fishdwl)
$(OUT)/fishweights.pdf: | $(CORE_DEPS)
	$(call run_task,fishweights)

# A task that writes several exhibits is a pattern rule, with % standing in for
# the ".", because make runs a pattern rule's recipe once for all its targets.
# The task reruns if any one of them is missing.
$(OUT)/fishsmooth-each%pdf $(OUT)/fishsmooth%pdf: | $(CORE_DEPS)
	$(call run_task,fishsmooth)
$(OUT)/summary_stats%tex $(OUT)/retail_rfcoeff%tex: $(COUNTY_PANEL) | $(CORE_DEPS) latex retaildata
	$(call run_task,retailsummary)

OPT_KAPPA_ARGS := --prod --nsim 200 --pen-lambda 0.1 --ny 5 --nz 5 \
  --lrange 1,2 --tp-range :bdp,:bsp,:micd,:mdwl,:dicd,:ddwl \
  --zout-range true,false --drop-range :onlyq --pweight-range true \
  --r1-range 0,0.02,0.04,0.06,0.08,0.1,0.12,0.14,0.16,0.18,0.2 \
  --rf-method raw

# The jobs are submitted to a Slurm cluster, with the cluster's settings at the
# top of scriptflow_ghmtv/sflow.py. Set SFLOW_MODE=hpc for a PBS cluster, or
# SFLOW_MODE=local to try and run them on your local machine.
SFLOW_MODE ?= slurm
SFLOW_OUT := $(OUT)/opt_kappa

# Changing the county panel or OPT_KAPPA_ARGS clears output/opt_kappa, so that
# Table 2 and Figure 14 are computed again from scratch.
.PHONY: FORCE
$(SFLOW_OUT)/inputs.cksum: $(COUNTY_PANEL) FORCE | retaildata
	@sum="$$(cksum < $(COUNTY_PANEL)) $(OPT_KAPPA_ARGS)"; \
	if [[ "$$(cat $@ 2>/dev/null)" != "$$sum" ]]; then \
	  rm -rf $(SFLOW_OUT) && mkdir -p $(SFLOW_OUT) && echo "$$sum" > $@; fi

$(OUT)/retail_opt_kappa.csv: $(SFLOW_OUT)/inputs.cksum | $(CORE_DEPS) $(CONDA_ENV) retaildata
	mkdir -p $(LOGS)
	rm -f $(SFLOW_OUT)/retail-res-[0-9]*.csv
	set -o pipefail; JULIA_BIN="$(JULIA_BIN)" $(CONDA_ENV)/bin/scriptflow_ghmtv run opt_kappa \
	  --mode $(SFLOW_MODE) $(OPT_KAPPA_ARGS) --out-dir $(SFLOW_OUT) 2>&1 | tee $(LOGS)/retailest.log
	cp $(SFLOW_OUT)/retail-res-[0-9]*.csv $@

$(OUT)/retail_opt_kappa%tex $(OUT)/retail_opt_kappa_welfare_bc_l2%pdf: $(OUT)/retail_opt_kappa.csv | $(CORE_DEPS) latex
	$(call run_task,retailexhibits)

# ── Retail data ───────────────────────────────────────────────────────────────
# See scripts/retail/README.md.
.PHONY: retaildata retailraw retailversions retailcheck
export RAW WORK STATA RETAIL_JOBS ALL_PI RETAIL_RSCRIPT

retailversions: | $(PYTHON_ENV) $(RETAIL_R_ENV)
	@$(PYTHON) scripts/retail/prepare.py versions --work "$$WORK" --stata "$$STATA"

ifneq ($(strip $(ALL_PI)),)
empty :=
space := $(empty) $(empty)
$(COUNTY_PANEL): $(subst $(space),\ ,$(ALL_PI))
endif

$(COUNTY_PANEL) retailraw: | $(PYTHON_ENV) $(RETAIL_R_ENV)
	@set -e -o pipefail; umask 077; mkdir -p $(LOGS); \
	args=(--raw "$$RAW" --work "$$WORK" --stata "$$STATA" --jobs "$$RETAIL_JOBS"); \
	if [[ "$@" == retailraw ]]; then args+=(--from-raw); \
	elif [[ -n "$$ALL_PI" ]]; then args+=(--store "$$ALL_PI"); fi; \
	$(PYTHON) scripts/retail/prepare.py build "$${args[@]}" 2>&1 | tee $(LOGS)/retaildata.log

# Only retaildata can start a build. retailcheck reads the file as it stands.
retaildata retailcheck: | $(PYTHON_ENV)
	@mkdir -p $(LOGS)
	@set -o pipefail; $(PYTHON) scripts/retail/prepare.py check 2>&1 | tee $(LOGS)/retailcheck.log
