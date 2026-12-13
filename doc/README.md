# ECE571f26_FinalProject — APB-Controlled SPI Master

SystemVerilog design and verification of an SPI master peripheral controlled
through an AMBA APB slave interface.

```
ECE571f26_FinalProject/
├── README.md
├── doc/                          paper, slides, reflection, waveform snapshots
│   ├── design_and_verification_spec.md   register map, FSM, verification plan
│   └── block_diagram.svg
├── RTL/                          design (synthesizable)
│   ├── spi_pkg.sv                register map / constants
│   ├── apb_spi_master.sv         top level
│   ├── apb_regs.sv               APB interface, registers, interrupts
│   ├── sync_fifo.sv              TX / RX FIFO
│   ├── spi_ctrl_fsm.sv           control FSM
│   ├── spi_clk_gen.sv            SCLK generator
│   └── spi_shifter.sv            shift registers
    └── tb/                       class-based testbench
            ├── tb_top.sv             top, test select, waveform dump, PASS/FAIL
            ├── apb_if.sv, spi_if.sv  interfaces (clocking blocks, modports)
            ├── tb_pkg.sv             package that includes the classes below
            ├── tb_types.sv         transactions, config decode
            ├── apb_agent.sv         APB driver + monitor
            ├── spi_agent.sv        SPI slave model + SPI monitor
            ├── scoreboard.sv       reference model and checker
            ├── coverage.sv        covergroups
            ├── env.sv              environment
            ├── tests.sv            17 tests
            └── apb_spi_sva.sv      assertions (bound into the DUT)
└── SIM/                          simulation
    ├── Makefile                  QuestaSim flow (compile, run, gui, regress, cov)
    ├── run.do                    GUI script: compile, load, add waves, run
    ├── wave.do                   wave window layout (grouped signals)
    ├── filelist.f                compile order
    ├── logs/                     transcripts (compile.log, <test>_<seed>.log)
    ├──cov/                       coverage details
    ├──waves/                     waveform files
   
```

## Quick start (Siemens QuestaSim)

```
cd SIM
make                               # compile + run test_sanity in batch mode
make run TEST=test_modes           # any test from the list below
make gui TEST=test_modes           # QuestaSim GUI with waveforms (same as: vsim -do "set TEST test_modes; do run.do")
make regress                       # every test + test_random with 5 seeds
make cov                           # merged coverage report -> cov/
```

Waveforms: `make run WAVES=wlf|vcd|both|none` (default WLF)

## Tests

| Test | What it covers |
|---|---|
| test_sanity | one 8-bit transfer and read-back |
| test_reset | reset values of all registers and pins |
| test_reg_rw | RW patterns, masks, RO/WO/W1C behaviour |
| test_apb_errors | unmapped/misaligned PSLVERR, TX overflow, RX underflow, no side effects |
| test_modes | modes 0–3 × 8/16/32/reserved × MSB/LSB × data patterns |
| test_clkdiv | DIV = 0 … 1000 with exact SCLK timing checks |
| test_burst | 8-word bursts with CS held low, FIFO full/empty |
| test_rx_overflow | streaming 12 words into an 8-deep RX FIFO |
| test_flush | TX and RX flush |
| test_cfg_change_busy | CTRL/CLKDIV written mid-burst only affect the next frame |
| test_enable_toggle | EN cleared mid-burst, then re-enabled |
| test_interrupts | every source, masking, W1C, event-vs-clear race |
| test_loopback | internal loopback in every mode |
| test_chip_select | all four chip selects |
| test_b2b_apb | back-to-back APB transfers with wait states and errors |
| test_reset_mid | reset in the middle of a frame, then recovery |
| test_random | constrained-random configuration, data, bursts and errors (`+ITERS=`) |
| test_reset_states | checking every possible state of setup, hold and recovery |

