# APB-Controlled SPI Master — Design and Verification Specification

ECE-571 Introduction to SystemVerilog, Fall 2026 — Final Project

This document describes what the design does and how it is verified. It is
the reference for the paper, slides and reflection that go in this folder.

---

## 1. Design overview

The design is an SPI master peripheral. A CPU configures it and moves data
through memory-mapped registers on an AMBA APB slave port; the peripheral
then exchanges words with an external SPI slave device.

![Block diagram](block_diagram.svg)

| Block | File | Function |
|---|---|---|
| Top level | `RTL/apb_spi_master.sv` | Connects all blocks; gates MOSI low when no slave is selected |
| APB interface + register file + interrupts | `RTL/apb_regs.sv` | APB handshake, address decode, PSLVERR, registers, W1C interrupt status, IRQ |
| TX / RX FIFO | `RTL/sync_fifo.sv` | 8 × 32-bit synchronous FIFOs with show-ahead read, flush, full/empty/level |
| Control FSM | `RTL/spi_ctrl_fsm.sv` | Sequences each frame, latches the configuration, drives CS, FIFO pops/pushes, events |
| Clock generator | `RTL/spi_clk_gen.sv` | Half-period tick counter and registered SCLK |
| Shift register | `RTL/spi_shifter.sv` | TX/RX shift registers, MSB/LSB first, 8/16/32 bits |
| Package | `RTL/spi_pkg.sv` | Register map, field positions, reset values, helpers |

### 1.1 Features

* AMBA APB slave (PSEL, PENABLE, PWRITE, PADDR[7:0], PWDATA/PRDATA[31:0], PREADY, PSLVERR)
* One wait state on RXDATA reads (all other accesses complete with zero wait states)
* SPI modes 0–3 (CPOL / CPHA), MSB-first or LSB-first
* 8, 16 or 32-bit words (reserved code behaves as 8 bits)
* 4 active-low chip selects
* SCLK = PCLK / (2 × (DIV + 1)), DIV = 0 … 65535
* 8-entry TX and RX FIFOs; continuous bursts with CS held low while TX data is available
* TX overflow, RX overflow and RX underflow detection
* Internal loopback (MOSI → MISO) for self-test
* Maskable interrupt with five sources

### 1.2 Register map

| Offset | Name | Access | Reset | Description |
|---|---|---|---|---|
| 0x00 | CTRL | RW | 0x0000_0000 | [0] EN, [1] CPOL, [2] CPHA, [3] LSB_FIRST, [5:4] WLEN (00=8, 01=16, 10=32, 11=8), [7:6] CS, [8] LOOPBACK, [9] TX_FLUSH (W, self-clearing), [10] RX_FLUSH (W, self-clearing) |
| 0x04 | CLKDIV | RW | 0x0000_0003 | [15:0] DIV, SCLK half period = DIV + 1 PCLK cycles |
| 0x08 | STATUS | RO | 0x0000_000A | [0] BUSY, [1] TX_EMPTY, [2] TX_FULL, [3] RX_EMPTY, [4] RX_FULL, [11:8] TX_LEVEL, [15:12] RX_LEVEL |
| 0x0C | TXDATA | WO | — | Write pushes a word into the TX FIFO (reads return 0) |
| 0x10 | RXDATA | RO | — | Read pops the oldest received word (1 wait state) |
| 0x14 | INT_EN | RW | 0x0000_0000 | Interrupt enables, same bit order as INT_STAT |
| 0x18 | INT_STAT | RW1C | 0x0000_0000 | [0] DONE, [1] TX_OVF, [2] RX_OVF, [3] RX_UNF, [4] IDLE |

`irq = |(INT_STAT & INT_EN)`. A new event in the same cycle as a W1C clear of
the same bit wins (the bit stays set).

### 1.3 APB error responses (PSLVERR)

| Condition | Result |
|---|---|
| Address above 0x18 | PSLVERR, no side effect, read data 0 |
| Address not word aligned (PADDR[1:0] ≠ 0) | PSLVERR, no side effect, read data 0 |
| Write TXDATA when the TX FIFO is full | PSLVERR, data dropped, INT_STAT.TX_OVF set |
| Read RXDATA when the RX FIFO is empty | PSLVERR, read data 0, INT_STAT.RX_UNF set |
| Write STATUS / RXDATA (read-only) | Ignored, no error |

### 1.4 SPI frame sequence (control FSM)

```
IDLE --EN & TX not empty: pop, latch config, CS low--> SETUP
SETUP --half period (CS setup time)-----------------> XFER
XFER --2N SCLK edges--------------------------------> DONE
DONE --push RX word; EN & TX not empty: pop next----> SETUP   (CS stays low: burst)
     --otherwise-------------------------------------> HOLD
HOLD --half period, then CS high--------------------> GAP
GAP  --half period (minimum CS high time)-----------> IDLE
```

The configuration (CPOL, CPHA, LSB, WLEN, CS, LOOPBACK, DIV) is latched when CS
goes low and held for the whole burst. Writes to CTRL/CLKDIV during a burst
only affect the next frame. Clearing EN during a burst lets the current word
finish and leaves the remaining words in the TX FIFO.

Edge rules (e = 0 … 2N−1, even = leading edge, odd = trailing edge):

| CPHA | Sample MISO | Shift MOSI |
|---|---|---|
| 0 | leading edges | trailing edges (bit 0 is on MOSI when CS falls) |
| 1 | trailing edges | leading edges except the first |

### 1.5 APB timing used by the design

```
          SETUP   ACCESS                 SETUP   WAIT    ACCESS
PCLK    _|‾|_|‾|_|‾|_|‾|_ ...         _|‾|_|‾|_|‾|_|‾|_|‾|_|‾|_
PSEL    __|‾‾‾‾‾‾‾‾‾‾|____             __|‾‾‾‾‾‾‾‾‾‾‾‾‾‾‾‾‾‾|____
PENABLE ______|‾‾‾‾‾‾|____             ______|‾‾‾‾‾‾‾‾‾‾‾‾‾‾|____
PWRITE  __|‾‾‾‾‾‾‾‾‾‾|____ (write)     ______________________________ (read)
PREADY  ______|‾‾‾‾‾‾|____             ______________|‾‾‾‾‾‾|____
                 ^ write happens                         ^ PRDATA sampled
```

---

## 2. Verification plan

### 2.1 Testbench architecture

Class-based SystemVerilog testbench (`RTL/tb`):

| Component | File | Role |
|---|---|---|
| `apb_if`, `spi_if` | `apb_if.sv`, `spi_if.sv` | Interfaces with clocking blocks and modports |
| `apb_driver` | `apb_agent.sv` | APB master (plays the CPU); single or back-to-back transfers, waits on PREADY |
| `apb_monitor` | `apb_agent.sv` | Passive; reports every completed transfer (incl. wait states, PSLVERR) |
| `spi_slave` | `spi_agent.sv` | Active SPI slave model; drives MISO for any mode/width/bit order with clock-to-out delay |
| `spi_monitor` | `spi_agent.sv` | Passive; decodes MOSI/MISO words and checks SPI timing |
| `scoreboard` | `scoreboard.sv` | Reference model of registers and FIFOs; end-to-end data checking |
| `coverage` | `coverage.sv` | Functional covergroups |
| `apb_spi_sva` | `apb_spi_sva.sv` | Assertions bound into the DUT with `bind` |
| `env`, tests | `env.sv`, `tests.sv` | Builds the environment; directed and constrained-random tests |
| `tb_top` | `tb_top.sv` | Clock, DUT, test selection (`+TEST=`), waveform dumping, PASS/FAIL |

### 2.2 Checking strategy

1. **Scoreboard (reference model)** — every TXDATA word accepted on APB must
   appear on MOSI in order (masked to the frame word length); every word on
   MISO (MOSI in loopback) must come back from RXDATA in order, with words
   received while the RX FIFO is full predicted as dropped; register
   read-back; PSLVERR prediction; STATUS level/flag prediction when the state
   is certain; chip select matches CTRL.CS.
2. **SPI monitor timing checks** — SCLK at CPOL at CS fall and rise; one chip
   select; CS unchanged inside a frame; no partial words; SCLK half period
   exactly (DIV+1) PCLK cycles; CS setup, hold and high times ≥ half period.
3. **Assertions** — APB protocol (AP1–AP7), DUT APB behaviour (AD1–AD3), SPI
   protocol (SP1–SP8), interrupt function (IN1) and event-vs-W1C priority (IN2).
4. **Directed checks inside tests** — exact register values, pin values, IRQ.

### 2.3 Feature → test → check matrix

| # | Feature / corner case | Test | Checked by |
|---|---|---|---|
| 1 | Reset values of registers and pins | test_reset, test_reset_mid | directed reads, pins |
| 2 | RW registers, masks, reserved bits | test_reg_rw | directed + scoreboard |
| 3 | RO registers ignore writes, WO reads 0, W1C | test_reg_rw, test_apb_errors | directed + scoreboard |
| 4 | Unmapped / misaligned → PSLVERR, no side effects | test_apb_errors, test_random | scoreboard, AD3 |
| 5 | TX overflow (write when full) | test_apb_errors, test_interrupts | scoreboard, INT_STAT |
| 6 | RX underflow (read when empty) | test_reset, test_apb_errors, test_b2b_apb | scoreboard, INT_STAT |
| 7 | RX overflow (words dropped) | test_rx_overflow, test_random | scoreboard drop model, INT_STAT |
| 8 | SPI modes 0–3 × 8/16/32/reserved × MSB/LSB | test_modes, test_random | scoreboard, SPI monitor, cg_spi |
| 9 | Data patterns 0s, 1s, alternating, random | test_modes, test_random | cg_spi.cp_mosi/cp_miso |
| 10 | Clock divider 0 (fastest) to 1000 | test_clkdiv, test_random | SPI monitor timing, SP7 |
| 11 | Bursts with CS held low, FIFO full/empty flags | test_burst | words per frame, STATUS |
| 12 | Continuous streaming > FIFO depth | test_rx_overflow, test_random | scoreboard |
| 13 | TX / RX flush | test_flush, test_random | STATUS, scoreboard |
| 14 | CTRL/CLKDIV changed mid-burst | test_cfg_change_busy | frame-latched decode, SP4 |
| 15 | EN cleared mid-burst and re-enabled | test_enable_toggle | word count, TX level |
| 16 | Every interrupt source, masking, W1C, W1C-vs-event race | test_interrupts | irq pin, IN1, IN2 |
| 17 | Loopback in every mode | test_loopback | scoreboard (RX = MOSI) |
| 18 | All four chip selects, one-hot | test_chip_select | scoreboard, SP1 |
| 19 | Back-to-back APB transfers, wait states, errors in a sequence | test_b2b_apb | AP1–AP7, scoreboard |
| 20 | Status reads while busy | test_b2b_apb | BUSY bit |
| 21 | Asynchronous reset in the middle of a frame | test_reset_mid | pins, registers, recovery |
| 22 | Everything randomized together | test_random | all of the above |

### 2.4 Functional coverage

| Covergroup | Items |
|---|---|
| `cg_spi` | mode, word length, bit order, CS, loopback, divider ranges, MOSI/MISO data patterns; crosses mode × wlen × order, mode × divider, mode × loopback |
| `cg_apb` | register/unmapped/misaligned × read/write, PSLVERR cases, wait states |
| `cg_fifo` | TX level at TXDATA writes and RX level at RXDATA reads (empty, low, high, full) |
| `cg_int` | each INT_STAT bit, irq, pending-but-masked |
| `cg_frame` | words per frame: single, burst, FIFO-full burst, longer streams |

Plus code coverage (line, condition, FSM, toggle, branch) and assertion
coverage (`vlog +cover=bcesft`, `vsim -coverage`), merged and reported with
`vcover` (`make cov`).

### 2.5 Testbench self-check (mutation testing)

To make sure the checkers really catch bugs, deliberate bugs were injected
into copies of the RTL; every one was detected by at least one test:

| Injected bug | Caught by |
|---|---|
| CPHA sample/shift edges swapped | test_modes, test_random |
| LSB-first receive bit placed wrong | test_modes, test_random |
| RXDATA wait state removed | test_sanity, test_random |
| MOSI always LSB-first | test_modes, test_sanity |
| RX overflow event never raised | test_rx_overflow, test_interrupts |
| FIFO "full" one entry early | test_apb_errors, test_burst |
| CLKDIV not latched per frame | test_cfg_change_busy |
| CS released between words of a burst | test_burst |
| Misaligned addresses not rejected | test_apb_errors, test_random |
| W1C clear wins over a new event | test_interrupts (IN2) |
| SCLK idle level ignores CPOL | test_modes |
| Reserved WLEN treated as 32 bits | test_modes |

---

## 3. Running the simulation (Siemens QuestaSim)

From `SIM/`:

```
make                              # compile (vlog) + run test_sanity in batch (vsim -c)
make run TEST=test_modes          # one test
make run TEST=test_random SEED=7 ITERS=200
make gui TEST=test_modes          # GUI run with waves (vsim -do "set TEST test_modes; do run.do")
make regress                      # all tests + random with 5 seeds
make cov                          # vcover merge + text/HTML reports in cov/
make run WAVES=vcd TEST=...       # VCD instead of WLF (also: both, none)
```

Transcripts go to `SIM/logs/`, waveforms to `SIM/waves/`, coverage databases
to `SIM/cov/`. Each log ends with `TEST PASSED` or `TEST FAILED`, the
scoreboard summary, the number of assertion failures and the functional
coverage per covergroup.
