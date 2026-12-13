#-------------------------------------------------------------------------------
# run.do : compile and run the testbench in the QuestaSim GUI with waveforms
#
# From the SIM directory:
#   vsim -do run.do                                  -> runs test_sanity
#   vsim -do "set TEST test_modes; do run.do"        -> runs another test
#
# Or, inside an open QuestaSim window (Transcript pane), from SIM/:
#   set TEST test_modes
#   do run.do
# Running "do run.do" again recompiles and reruns (e.g. after editing code).
#-------------------------------------------------------------------------------

# test to run and random seed (defaults)
if {![info exists TEST]} { set TEST test_sanity }
if {![info exists SEED]} { set SEED 1 }

# end any simulation that is already loaded
catch { quit -sim }

# compile design + testbench into the work library
vlib work
vmap work work
vlog -sv -timescale 1ns/1ps -f filelist.f

# load the testbench; -onfinish stop keeps the waveforms open after $finish
vsim -voptargs=+acc -sv_seed $SEED -onfinish stop work.tb_top +TEST=$TEST

# add the signals to the Wave window (grouped layout)
do wave.do
# to see every signal in the design instead, use:
# add wave -r /*

run -all
wave zoom full
