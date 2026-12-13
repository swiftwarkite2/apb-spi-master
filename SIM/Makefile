#-------------------------------------------------------------------------------
# Makefile : Siemens QuestaSim flow for the APB-controlled SPI master
#
#   make                          compile + run TEST in batch mode (default test_sanity)
#   make run TEST=test_random SEED=7 ITERS=200
#   make gui TEST=test_modes      run in the QuestaSim GUI with waveforms (uses run.do)
#   make regress                  every test + test_random with several seeds
#   make bug BUG=3                run the test that catches injected bug 3 (batch)
#   make bug-gui BUG=3            same, in the GUI with the waves zoomed on the bug
#   make bugs                     all 12 injected bugs, batch, with a summary
#   make cov                      merge coverage and write text + HTML reports
#   make clean
#
# Waveforms : WAVES=wlf (default, QuestaSim) | vcd | both | none
# Logs      : logs/compile.log, logs/<test>_<seed>.log
# Waves     : waves/<test>_<seed>.wlf  (and .vcd if requested)
# Coverage  : cov/<test>_<seed>.ucdb, merged into cov/merged.ucdb
#-------------------------------------------------------------------------------

TEST    ?= test_sanity
SEED    ?= 1
ITERS   ?= 60
WAVES   ?= wlf
VERBOSE ?= 0

RAND_SEEDS ?= 1 2 3 4 5
TESTS = test_sanity test_reset test_reg_rw test_apb_errors test_modes \
        test_clkdiv test_burst test_rx_overflow test_flush \
        test_cfg_change_busy test_enable_toggle test_interrupts \
        test_loopback test_chip_select test_b2b_apb test_reset_mid test_reset_states

TOP  = tb_top
NAME = $(TEST)_$(SEED)

# --- compile ------------------------------------------------------------------
# +cover=bcesft : branch, condition, expression, statement, FSM, toggle coverage
# VLOG_OPTS = -sv -timescale 1ns/1ps -f filelist.f +cover=bcesft -lint
# code coverage on RTL only; testbench compiled without +cover
VLOG_COMMON = -sv -timescale 1ns/1ps
VLOG_RTL    = $(VLOG_COMMON) -f rtl.f +cover=bcesft -lint
VLOG_TB     = $(VLOG_COMMON) -f tb.f

# --- simulate -----------------------------------------------------------------
# +acc keeps every signal visible for waveforms and debug
VSIM_OPTS = -voptargs="+acc" -coverage -sv_seed $(SEED) \
            +TEST=$(TEST) +ITERS=$(ITERS) \
            -l logs/$(NAME).log

ifneq (,$(filter $(WAVES),wlf both))
  VSIM_OPTS += -wlf waves/$(NAME).wlf
  LOG_CMD = log -r /*;
else
  LOG_CMD =
endif
ifneq (,$(filter $(WAVES),vcd both))
  VSIM_OPTS += +VCD=waves/$(NAME).vcd
endif
ifeq ($(VERBOSE),1)
  VSIM_OPTS += +VERBOSE
endif

# batch commands: save this run's coverage, record waves, run, exit
BATCH_DO = coverage save -onexit cov/$(NAME).ucdb; $(LOG_CMD) run -all; quit -f

.PHONY: all compile run gui regress cov clean bug bug-gui bugs

all: run

compile: work/_info

work/_info: rtl.f tb.f $(wildcard ../RTL/*.sv) $(wildcard ../RTL/tb/*.sv)
	@mkdir -p logs
	@if [ ! -d work ]; then vlib work; fi
	vmap work work
	vlog $(VLOG_RTL) -l logs/compile_rtl.log
	vlog $(VLOG_TB)  -l logs/compile_tb.log

run: compile
	@mkdir -p logs waves cov
	vsim -c work.$(TOP) $(VSIM_OPTS) -onfinish exit -do "$(BATCH_DO)"
	@grep -E "TEST (PASSED|FAILED)" logs/$(NAME).log

# GUI: run.do compiles, loads the testbench, adds waves and runs
gui:
	vsim -do "set TEST $(TEST); set SEED $(SEED); do run.do"

regress: compile
	@mkdir -p logs waves cov
	@rm -f logs/regression_summary.txt
	@for t in $(TESTS); do \
	  $(MAKE) --no-print-directory run TEST=$$t SEED=1 WAVES=$(WAVES) > /dev/null 2>&1; \
	  r=$$(grep -oE "TEST (PASSED|FAILED)" logs/$${t}_1.log || echo "NO RESULT"); \
	  printf "%-24s seed %-4s %s\n" $$t 1 "$$r" | tee -a logs/regression_summary.txt; \
	done
	@for s in $(RAND_SEEDS); do \
	  $(MAKE) --no-print-directory run TEST=test_random SEED=$$s ITERS=150 WAVES=$(WAVES) > /dev/null 2>&1; \
	  r=$$(grep -oE "TEST (PASSED|FAILED)" logs/test_random_$${s}.log || echo "NO RESULT"); \
	  printf "%-24s seed %-4s %s\n" test_random $$s "$$r" | tee -a logs/regression_summary.txt; \
	done
	@echo "------------------------------------------------------------"
	@echo " passed: $$(grep -c PASSED logs/regression_summary.txt)   failed: $$(grep -vc PASSED logs/regression_summary.txt)"

# Bug injection (see bug_inject.do and doc/bug_injection_guide.md).
# The clean design in the "work" library is not touched.
BUG ?= 1
bug:
	@mkdir -p logs
	vsim -c -do "set BUG $(BUG); do bug_inject.do"

bug-gui:
	vsim -do "set BUG $(BUG); do bug_inject.do"

bugs:
	@mkdir -p logs
	@rm -f logs/bug_summary.txt
	@for b in 1 2 3 4 5 6 7 8 9 10 11 12; do \
	  vsim -c -do "set BUG $$b; do bug_inject.do" > /dev/null 2>&1; \
	  log=$$(ls -t logs/bug$${b}_*.log 2>/dev/null | head -1); \
	  if grep -q "TEST FAILED" $$log 2>/dev/null; then r="DETECTED (TEST FAILED)"; \
	  elif grep -q "TEST PASSED" $$log 2>/dev/null; then r="NOT DETECTED (TEST PASSED)"; \
	  else r="NO RESULT - see $$log"; fi; \
	  printf "bug %-3s %-36s %s\n" $$b "$$(basename $$log .log)" "$$r" | tee -a logs/bug_summary.txt; \
	done

# Merge every saved UCDB and report code, functional (covergroup) and
# assertion coverage. On older Questa releases use "-htmldir" instead of
# "-output" for the HTML report.
cov:
	vcover merge -out cov/merged.ucdb cov/*_*.ucdb
	vcover report -summary cov/merged.ucdb                     > cov/coverage_summary.txt
	vcover report -details -cvg -assert cov/merged.ucdb          > cov/coverage_details.txt
	vcover report -html -output cov/html cov/merged.ucdb
	vcover report -details -code bcefst -output cov/code_details.txt cov/merged.ucdb
	@cat cov/coverage_summary.txt
	@echo "HTML report: cov/html/index.html"

clean:
	rm -rf work transcript vsim.wlf *.wlf *.vcd wlf* modelsim.ini.bak \
	       cov waves logs/*.log logs/regression_summary.txt \
	       bug_rtl bug_work logs/bug_summary.txt
