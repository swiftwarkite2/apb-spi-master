#-------------------------------------------------------------------------------
# wave.do : QuestaSim wave window layout for the APB-controlled SPI master
# Called by run.do after the testbench is loaded (live simulation only).
#-------------------------------------------------------------------------------
onerror {resume}
quietly WaveActivateNextPane {} 0

add wave -noupdate -divider {Clock / reset}
add wave -noupdate /tb_top/dut/pclk
add wave -noupdate /tb_top/dut/presetn

add wave -noupdate -divider {APB}
add wave -noupdate /tb_top/dut/psel
add wave -noupdate /tb_top/dut/penable
add wave -noupdate /tb_top/dut/pwrite
add wave -noupdate -radix hexadecimal /tb_top/dut/paddr
add wave -noupdate -radix hexadecimal /tb_top/dut/pwdata
add wave -noupdate -radix hexadecimal /tb_top/dut/prdata
add wave -noupdate /tb_top/dut/pready
add wave -noupdate /tb_top/dut/pslverr

add wave -noupdate -divider {SPI pins}
add wave -noupdate /tb_top/dut/cs_n
add wave -noupdate /tb_top/dut/sclk
add wave -noupdate /tb_top/dut/mosi
add wave -noupdate /tb_top/dut/miso
add wave -noupdate /tb_top/dut/irq

add wave -noupdate -divider {Control FSM}
add wave -noupdate /tb_top/dut/u_fsm/state_q
add wave -noupdate -radix unsigned /tb_top/dut/u_fsm/edge_q
add wave -noupdate /tb_top/dut/u_clkgen/tick
add wave -noupdate /tb_top/dut/u_fsm/sample
add wave -noupdate /tb_top/dut/u_fsm/shift
add wave -noupdate /tb_top/dut/u_fsm/cpol_l
add wave -noupdate /tb_top/dut/u_fsm/cpha_l
add wave -noupdate -radix unsigned /tb_top/dut/u_fsm/nbits_l
add wave -noupdate -radix unsigned /tb_top/dut/u_fsm/div_l

add wave -noupdate -divider {Shift registers}
add wave -noupdate -radix hexadecimal /tb_top/dut/u_shifter/tx_sr
add wave -noupdate -radix hexadecimal /tb_top/dut/u_shifter/rx_sr

add wave -noupdate -divider {FIFOs}
add wave -noupdate -radix unsigned /tb_top/dut/u_tx_fifo/level
add wave -noupdate -radix unsigned /tb_top/dut/u_rx_fifo/level
add wave -noupdate /tb_top/dut/u_tx_fifo/full
add wave -noupdate /tb_top/dut/u_rx_fifo/full

add wave -noupdate -divider {Registers}
add wave -noupdate -radix hexadecimal /tb_top/dut/u_regs/ctrl_q
add wave -noupdate -radix unsigned    /tb_top/dut/u_regs/clkdiv_q
add wave -noupdate -radix binary      /tb_top/dut/u_regs/int_en_q
add wave -noupdate -radix binary      /tb_top/dut/u_regs/int_stat_q

TreeUpdate [SetDefaultTree]
configure wave -namecolwidth 220
configure wave -valuecolwidth 90
configure wave -signalnamewidth 1
configure wave -timelineunits ns
update
