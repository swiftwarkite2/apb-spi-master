# APB-Controlled SPI Master (SystemVerilog)

An SPI master peripheral with an AMBA APB slave interface, plus a layered, class-based SystemVerilog testbench. Final project for ECE 571 (Introduction to SystemVerilog), Portland State University, Fall 2026. Four-person team.

![Block diagram](doc/block_diagram.svg)

## Design
- AMBA APB 3 slave interface with memory-mapped control, status, clock-divider, interrupt and data registers
- All four SPI modes (CPOL/CPHA), 8/16/32-bit words, MSB- or LSB-first
- Four chip selects, programmable serial clock divider
- 8-entry TX and RX FIFOs, maskable interrupts with write-1-to-clear, internal loopback

| File | Purpose |
|---|---|
| `RTL/apb_spi_master.sv` | Top level |
| `RTL/apb_regs.sv` | APB register block |
| `RTL/spi_ctrl_fsm.sv` | Transfer control FSM |
| `RTL/spi_shifter.sv` | Shift register (MOSI out, MISO in) |
| `RTL/spi_clk_gen.sv` | Serial clock generator |
| `RTL/sync_fifo.sv` | TX/RX FIFOs |
| `RTL/spi_pkg.sv` | Shared types and register map |

## Verification
Layered testbench in `RTL/tb/`: APB driver and monitor, SPI slave model and monitor, a reference-model scoreboard, SVA protocol assertions bound into the design, and functional covergroups. It runs 16 directed tests plus a constrained-random test over multiple seeds.

**Results** (QuestaSim, see `SIM/logs/regression_summary.txt` and `SIM/cov/coverage_summary.txt`):
- Full regression passes
- Total coverage **97.56%**: 100% of assertions and covergroup bins, 99.41% statements, 99.07% branches
- Bug-injection check: 12 bugs were injected into copies of the RTL one at a time, and the testbench caught all 12

The complete test list and register details are in `doc/README.md` and `doc/design_and_verification_spec.md`. The full write-up is `doc/APB_SPI_Final_Project_report_IEEE.pdf`.

## How to run (Siemens QuestaSim)
cd SIM
make                          # compile + run test_sanity
make run TEST=test_modes      # run one test
make gui TEST=test_modes      # open with waveforms
make regress                  # all tests + random seeds
make cov                      # merged coverage report

## How this was built
The RTL and testbench code were generated and refined over several iterations with an AI assistant (Claude). The team wrote the requirements and specification, directed the architecture, ran the simulations, debugged failures and decided what to change.

**My role (Ethan Brown):** I studied the design until I knew it thoroughly: its architecture, the register set, and the signals and timing between the CPU, the SPI master and the SPI slave. I reviewed the reset, register-access and APB error-handling tests, ran simulations and helped debug failures. I wrote a quarter of the final report and slides, edited the full report, and presented my part at the final showcase.

**Team:** Sreya Reddy Mallam, Madhumitha Etta, Preethi Reddy Govindu, Ethan Brown
