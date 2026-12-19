# Hazard-Map Accelerator on the Zybo Z7-10

**ECE 520/L System-on-Chip Design · Final Project · Fall 2026 · Prof. Aaron Nanas**
**Author:** Andres Riano
**Board:** Digilent Zybo Z7-10 (Zynq-7010) · **Tools:** Vivado 2023.2 and Vitis Unified IDE 2023.2

| | |
|---|---|
| **Demo video** | https://youtu.be/6F-hKdgwXKI |
| **How to run it on a board** | [RUN-ON-ZYBO.md](RUN-ON-ZYBO.md) |
| **Result in one line** | 6 of 6 test terrains come out bit-exact (hardware = C = Python), and the hardware does one 64 × 64 map in 105 microseconds |

This README is the final project report.

---

## 1. Overview

**The problem.** A rover has to know where it can drive. It has a height map of the ground:
a grid of 64 × 64 squares, and each square has a height in millimetres. For every square I
want an answer: is it **SAFE**, **CAUTION** or **BLOCKED**?

**The rule.** For each square I look at it and its 8 neighbours, a 3 × 3 block, and ask two
questions:

- **Slope:** what is the biggest height jump from the middle square to any neighbour?
- **Roughness:** what is the tallest square minus the lowest square in the 3 × 3 block?

If either number reaches the "blocked" limit, the square is BLOCKED. If either one reaches the
"caution" limit, it is CAUTION. Otherwise it is SAFE.

**What I built.** A custom AXI4-Lite (Advanced eXtensible Interface, Lite version) peripheral
in the FPGA (Field-Programmable Gate Array) part of the Zynq that does this check for all
4,096 squares, one square per clock. A bare-metal C program on the ARM processor loads the
map, starts the hardware, reads the answers back, does the same math in C, and checks that
the hardware, the C and a Python model all give exactly the same answer.

**Goals.**

1. Do the hazard check in hardware as my own AXI peripheral.
2. Prove it is bit-exact against C and Python.
3. Measure how much faster it is, and be honest about where the time goes.

**Why an FPGA / SoC (System on Chip) and not a microcontroller.** It is the same small piece
of math on every square. Hardware can do one square every clock, and it takes the same time
no matter what the ground looks like: 4,227 clocks, every map, every run. A processor goes
square by square, and its time changes with the data (2.9 to 3.8 milliseconds in my runs).
The Zynq lets me keep the easy-to-change parts (loading, checking, printing) in C and put
only the repeated math in the fabric.

```mermaid
flowchart LR
    PC["PC: serial terminal"]
    subgraph PS["PS: ARM Cortex-A9 running hz_main.c"]
        C["load map, start, read back, check, time, print"]
    end
    subgraph PL["PL: hz_axi, my AXI4-Lite peripheral"]
        REG["16 registers"]
        GRID["grid memory: 4,096 heights x 16 bits"]
        ENG["hz_engine: 3 x 3 window, 1 square per clock"]
        HAZ["hazard memory: 256 words x 32 bits"]
        REG --> GRID --> ENG --> HAZ --> REG
    end
    C <-->|"AXI4-Lite at 0x43C0_0000"| REG
    C -->|"UART over USB, 115200 baud"| PC
```

*PS = Processing System (the ARM side of the Zynq). PL = Programmable Logic (the FPGA side).
UART = Universal Asynchronous Receiver-Transmitter (the serial port).*

---

## 2. System Architecture

### What runs where, and why

| Part | Where | Why |
|---|---|---|
| The hazard math (slope, roughness, code) | **PL** | It is the same math 4,096 times, so the hardware does one square per clock |
| The two memories (heights in, codes out) | **PL, inside my peripheral** | The engine reads one height every clock without waiting on the bus |
| Load the map, start, wait, read back | **PS (C)** | Step-by-step control that runs once. Easy to change in C |
| Check against C and Python, time it, print | **PS (C)** | Checking and reporting |
| The four limits (thresholds) | **Registers, written by C** | The rover's real limits are not decided yet, so software sets them without a new bitstream |
| Bus between PS and PL | **AXI4-Lite with polling** | The simplest bus I could fully test. It costs speed (see section 7) |
| PL clock | **40 MHz** | 50 MHz did not pass timing (see section 7) |

### Block design

![Vivado block design: ZYNQ7 Processing System, AXI Interconnect, Processor System Reset and hz_axi_0](images/block_design.png)

| Block | What it is |
|---|---|
| `ps7` | ZYNQ7 Processing System with the Zybo Z7-10 board preset. `FCLK_CLK0` is set to 40 MHz and clocks everything in the PL |
| `ps7_axi_periph` | AXI Interconnect, added by Vivado's connection automation. It connects the PS port `M_AXI_GP0` to my peripheral |
| `rst_ps7_40M` | Processor System Reset, also added by the automation |
| `hz_axi_0` | My peripheral. It is added as an RTL (register-transfer level) module reference straight from `src/hz_axi.v`, not as a packaged IP (intellectual property) core |

- Base address of `hz_axi_0`: **`0x43C0_0000`**, range 4K.
- No interrupts. The C program polls a status register.
- The block design is made by the script `build/1_project.tcl`.

---

## 3. Hardware Design (PL)

There are two Verilog modules: `hz_engine.v` (the math) and `hz_axi.v` (the bus wrapper,
the registers and the two memories).

### 3.1 The rule, exactly

For the square at row R, column C, the **window** is every square in rows R−1 to R+1 and
columns C−1 to C+1 **that is inside the grid**. At the edge of the map the window just has
fewer squares.

| Quantity | Definition |
|---|---|
| `slope` | the largest \|h(neighbour) − h(centre)\| over the window |
| `rough` | max(window) − min(window), centre included |
| code | **BLOCKED (2)** if `slope >= SLOPE_BLOCK` or `rough >= ROUGH_BLOCK`; else **CAUTION (1)** if `slope >= SLOPE_CAUT` or `rough >= ROUGH_CAUT`; else **SAFE (0)** |

- Heights are unsigned 16-bit numbers in millimetres.
- All comparisons are `>=`. The tests sit exactly on a limit on purpose, to catch a `>`.
- BLOCKED is checked first, so a cliff can never come out as CAUTION.
- `rough` (max minus min in a patch) is the same idea as the "step hazard" check in the
  navigation software of NASA's Mars rovers [9].

**Limits used on the board** (the squares are 64 mm wide):

| Limit | Value | Where it comes from |
|---|---|---|
| `SLOPE_CAUT` | 17 mm | about 15 degrees over one 64 mm square |
| `SLOPE_BLOCK` | 30 mm | about 25 degrees over one 64 mm square |
| `ROUGH_CAUT` | 40 mm | |
| `ROUGH_BLOCK` | 80 mm | |

These are placeholders. The rover they are meant for (my senior design project) has not
fixed its real slope limit yet. That is why they are in registers.

### 3.2 The engine: `src/hz_engine.v`

The engine reads the map out of memory once, left to right and top to bottom, one height
per clock. It is a 3-stage pipeline:

| Stage | What happens |
|---|---|
| **0** | Two counters pick the position and make the read address for the grid memory |
| **1** | The height arrives from the memory one clock later. Two **line buffers** hold the last two rows. The new column of 3 values shifts into a 3 × 3 window |
| **2** | The window is complete. The engine works out `slope`, `rough` and the 2-bit code, and shifts the code into a 32-bit word. Every 16th code it writes one word to the hazard memory |

- **Line buffers.** Each height is read from memory only once, but the window still sees
  3 rows, because the two line buffers remember the two rows above.
- **Edges.** A neighbour that is outside the grid is replaced by the centre value. That adds
  a difference of 0 to the slope, and the centre is already in the max and the min, so it
  cannot change the answer. This gives the same result as leaving the missing squares out.
- **Why 4,227 clocks and not 4,096.** The engine walks 65 × 65 positions, not 64 × 64. A
  square's window is only full after the row below it and the column to its right have come
  in, so there is one extra column and one extra row. 65 × 65 = 4,225, plus 2 clocks of
  pipeline = **4,227 clocks**. At 40 MHz that is **105.7 microseconds** (the C program
  prints 105 because it uses integer division).
- **Slope and roughness** are built as trees of 2-input max and min functions, 3 levels deep
  for the 8 neighbours.
- **No DSP (digital signal processing) slices.** The read address is `row * 64 + column`, and
  a multiply by 64 is only a shift.
- The grid size is set by the parameters `W` and `H`. The row and column counters count 0 to
  64, so they are 7 bits wide, not 6.

### 3.3 The AXI wrapper: `src/hz_axi.v`

The wrapper follows the Vivado AXI4-Lite peripheral template from Lab 4, with 16 registers.
It holds the registers, the two memories and one instance of `hz_engine`.

**Register map** (offsets from `0x43C0_0000`):

| Offset | Name | Access | What it does |
|---|---|---|---|
| 0x00 | `ID` | read only | Always reads `0x4841_5A01` ("HAZ" in ASCII plus version 1). The C program checks this first |
| 0x04 | `CTRL` | write only | Writing 1 to bit 0 makes a **START** pulse that is exactly one clock long |
| 0x08 | `STATUS` | read only | bit 0 = BUSY · bit 1 = DONE (stays on until the next START) · bit 2 = MAP_VALID |
| 0x0C | `SLOPE_CAUT` | read / write | bits [15:0], in mm |
| 0x10 | `SLOPE_BLOCK` | read / write | bits [15:0], in mm |
| 0x14 | `ROUGH_CAUT` | read / write | bits [15:0], in mm |
| 0x18 | `ROUGH_BLOCK` | read / write | bits [15:0], in mm |
| 0x1C | `GRID_ADDR` | read / write | bits [11:0]: which square the next `GRID_DATA` write goes to. It adds 1 by itself after each write |
| 0x20 | `GRID_DATA` | write only | Each write stores one height (bits [15:0]) in the grid memory |
| 0x24 | `HAZ_ADDR` | read / write | bits [7:0]: which result word to read, 0 to 255 |
| 0x28 | `HAZ_DATA` | read only | 16 codes. Square k of the word is at bits [2k+1 : 2k] |
| 0x2C | `CYCLES` | read only | Clocks counted from START to DONE |
| 0x30 to 0x3C | reserved | | Kept for a route checker that I did not build. Nothing uses them |

- **Loading a map:** write 0 to `GRID_ADDR` once, then write 4,096 heights to `GRID_DATA`.
- **Result packing:** 2 bits per square, 16 squares per word, 4,096 squares = 256 words.
- **Writes to read-only registers do nothing.** Those registers have no storage at all.
- **Only full 32-bit writes count.** That is what `Xil_Out32` sends.
- **One safety rule: MAP_VALID.** It turns on when a run finishes. It turns off on START, on
  any grid write and on any threshold write. So a result that no longer matches its inputs is
  never marked as valid.
- **Reading `HAZ_DATA` has no side effect.** The software writes `HAZ_ADDR` in one bus
  transaction and reads `HAZ_DATA` in another, so the memory output has settled long before.

**Memories.** Both are plain Verilog arrays with a clocked read and the attribute
`ram_style = "block"`, so Vivado turns them into BRAM (block random-access memory) by itself:

| Memory | Size | Holds |
|---|---|---|
| `grid_mem` | 4,096 × 16 bits | the heights |
| `haz_mem` | 256 × 32 bits | the hazard codes, 16 per word |

**Xilinx / AMD IP cores used:** the ZYNQ7 Processing System, an AXI Interconnect and a
Processor System Reset. I did not use the Block Memory Generator. The two memories are in my
own Verilog.

---

## 4. Software Design (PS)

The program is `sw/hz_main.c`. It is bare-metal C (no operating system), built in Vitis
Unified IDE 2023.2 on a platform made from the Vivado hardware file (`.xsa`). It starts from
the Hello World template, which supplies `platform.c` and `platform.h`.

**What `main` does:**

1. Reads `ID`. If it is not `0x48415A01`, it prints an error and stops.
2. Writes the four limits.
3. For each of the 6 test terrains in `sw/terrains.h`:
   1. loads the 4,096 heights (`hz_load`),
   2. writes START and polls `STATUS` until DONE (`hz_run`),
   3. reads `CYCLES`,
   4. reads back the 256 result words (`hz_read`),
   5. runs the same rule in C (`c_reference`),
   6. compares the hardware words and the C words against the Python golden words,
   7. prints the map, the compare result and the times.
4. Prints `ALL TERRAINS BIT-EXACT (HW = C = Python)` if every terrain matched.

**The driver for my peripheral** is four short functions that use `Xil_Out32` and `Xil_In32`:

| Function | What it does |
|---|---|
| `hz_load` | `GRID_ADDR` = 0, then 4,096 writes to `GRID_DATA` |
| `hz_run` | write 1 to `CTRL`, then read `STATUS` until bit 1 (DONE) is on |
| `hz_read` | for word 0 to 255: write `HAZ_ADDR`, read `HAZ_DATA` |
| `print_map` | 64 lines of 64 characters: `.` SAFE, `+` CAUTION, `#` BLOCKED |

**How the times are measured.**

- **Hardware compute** comes from the `CYCLES` register divided by the PL clock (40 MHz).
- **Everything else** is measured with the ARM global timer, a 64-bit counter that runs at
  half the processor clock.
- Printing the map is outside every time stamp.

**Choices I made in Vitis.**

- In Vitis Unified 2023.2 the header is `xiltimer.h`. The older `xtime_l.h` is not there.
- `XTime_GetTime()` gave me 0 for every time, because it read a timer that was never started.
  So the program starts the ARM global timer and reads it directly at `0xF8F00200`.
- `COUNTS_PER_SECOND` is a macro that expands to `FREQ/2` with no parentheses. I had to wrap
  it in parentheses, or the times come out 4 times too small.
- The C reference was built with the Vitis default, no optimization (`-O0`).

---

## 5. Interfaces and Peripherals

| Interface | Used for |
|---|---|
| Micro-USB port `J12` (PROG UART) | One cable does everything: it programs the board over JTAG (Joint Test Action Group, the programming and debug port) and carries the UART output back to the PC |
| UART | 115200 baud, 8 data bits, no parity, 1 stop bit |
| Boot jumper `JP5` | Must be on **JTAG**. On QSPI (the on-board flash memory) the factory demo starts up and its text gets mixed into the UART output |
| AXI4-Lite, PS port `M_AXI_GP0` | The only connection between the C program and my peripheral |

- **No PMODs (peripheral modules) and no external chips.** The input is a stored map, so
  everything is on the board. On a real rover the map would come from its sensors.
- No switches, buttons or LEDs are used by the design.

---

## 6. Verification and Testing

**Strategy: one referee, and everything has to match it.** A Python program
(`python/make_terrain.py`) works out the right map with plain loops, written differently from
the hardware on purpose so the two do not share a bug. Every level after it has to match it
word for word. The testbenches check themselves and print PASS or FAIL.

| Level | What it tests | Result |
|---|---|---|
| 1. Python self-test | Python against 5 result words worked out by hand on 4 × 4 grids | 5 of 5 match |
| 2. `sim/tb_hz_tiny.v` | The engine on the same five 4 × 4 grids: flat, rock, ramp across, wall, ramp down | **5 / 5 PASS** |
| 3. `sim/tb_hz_full.v` | The engine alone on six 64 × 64 terrains, 256 words each, against Python | **6 / 6 PASS** |
| 4. `sim/tb_hz_axi.v` | The whole peripheral through AXI4-Lite, the same way the C program uses it. It also checks that `ID` is read only, a register read-back, `GRID_ADDR` after 4,096 writes, and MAP_VALID | **6 / 6 PASS** |
| 5. On the board | Hardware against Python and C against Python, on the Zybo Z7-10 | **6 / 6 bit-exact, 0 of 256 words differ** |

**The five hand cases.** They sit exactly on the limits on purpose:

| # | 4 × 4 grid | Expected word |
|---|---|---|
| 0 | flat, 100 everywhere | `0x00000000` |
| 1 | one rock of 130 at (1,1) | `0x00151515` |
| 2 | ramp across, +7 per column | `0x14141414` |
| 3 | wall, +40 per column | `0x69696969` |
| 4 | ramp down, +7 per row | `0x00555500` |

- Case 2 puts the inside columns at `rough` = 14, exactly the caution limit. With `>`
  instead of `>=` the answer changes.
- Case 4 is case 2 turned 90 degrees. If rows and columns were swapped anywhere, the two
  cases would trade answers.

**The six 64 × 64 terrains** (base height 10,000 mm):

| Terrain | What it is | Map (out of 4,096 squares) |
|---|---|---|
| `flat` | flat ground | 4,096 SAFE |
| `ramp20` | 20-degree ramp, 23 mm per square | 4,096 CAUTION |
| `rock` | one rock 100 mm tall | 9 BLOCKED (its 3 × 3), 4,087 SAFE |
| `crater` | bowl 400 mm deep, radius 8 squares | 244 BLOCKED, 12 CAUTION, 3,840 SAFE |
| `wall` | 25 mm step at column 32 | 128 CAUTION (a strip 2 squares wide), 3,968 SAFE |
| `rough` | random bumps of 0 to 40 mm | 1,366 BLOCKED, 2,457 CAUTION, 273 SAFE |

### Simulation results

`tb_hz_tiny`, 5 / 5 PASS:

![Vivado simulation of tb_hz_tiny with 5 of 5 PASS in the Tcl console](images/sim_tb_hz_tiny.png)

`tb_hz_axi`, 6 / 6 terrains PASS over AXI, `CYCLES = 4227` on every terrain:

![Vivado Tcl console for tb_hz_axi: ID OK, read-back OK, 6 of 6 terrains PASS over AXI](images/sim_tb_hz_axi.png)

The `CYCLES` register reads 4,227 in simulation and on the board. The two engine-only
testbenches count from the start pulse to the done pulse, so they print a slightly bigger
number (29 for the 4 × 4 grids and 4,229 for the 64 × 64 grids).

### On the board

The serial output of the last terrain and the final line:

![Serial terminal: 0 of 256 words differ, BIT-EXACT, and ALL TERRAINS BIT-EXACT](images/serial_output.png)

The input for the crater terrain (darker is lower) and the six maps the design produces
(green = SAFE, yellow = CAUTION, red = BLOCKED):

| crater heights | flat | ramp20 | rock | crater | wall | rough |
|---|---|---|---|---|---|---|
| <img src="images/height_crater.png" width="110"> | <img src="images/map_flat.png" width="110"> | <img src="images/map_ramp20.png" width="110"> | <img src="images/map_rock.png" width="110"> | <img src="images/map_crater.png" width="110"> | <img src="images/map_wall.png" width="110"> | <img src="images/map_rough.png" width="110"> |

These pictures are drawn from the Python model. The board prints the same maps as text, and
the compare on the board shows 0 of 256 words different for every terrain.

---

## 7. Results

### Resource utilization (post-implementation, Zynq-7010)

![Vivado utilization table](images/utilization.png)

| Resource | Used | Available | Percent |
|---|---|---|---|
| LUT (look-up table) | 1,613 | 17,600 | 9.16% |
| LUTRAM (look-up tables used as memory) | 76 | 6,000 | 1.27% |
| FF (flip-flop) | 1,062 | 35,200 | 3.02% |
| BRAM (block RAM tiles) | 3 | 60 | 5.00% |
| DSP slices | 0 | 80 | 0% |
| BUFG (global clock buffer) | 1 | 32 | 3.13% |

These numbers are for the whole design: the processing system wrapper, the interconnect, the
reset block and my peripheral.

### Timing

![Vivado timing summary: WNS 2.17 ns, TNS 0 ns, 0 failing endpoints](images/timing_summary.png)

| Clock | Period | WNS (worst negative slack) | Result |
|---|---|---|---|
| 50 MHz | 20 ns | −1.488 ns | **Failed** |
| **40 MHz** | 25 ns | **+2.170 ns** | **Met.** TNS (total negative slack) = 0 ns, 0 failing endpoints out of 2,873 |

- **The main clock is 40 MHz** (`FCLK_CLK0` from the PS).
- **Why 50 MHz failed.** The slow path is stage 2 of the engine. In one clock it does the 8
  neighbour selections, the 8 differences, the max tree, the compares, the code and the pack
  into the word. That path was 25 logic levels and about 20.8 ns, which does not fit in 20 ns.
- At 40 MHz the period is 25 ns and it fits with 2.17 ns to spare.
- The fix for a faster clock would be one more register stage between `slope` / `rough` and
  the compare. I did not do it, because 40 MHz was enough for this project.

### Speed (measured on the Zybo Z7-10)

All times are in microseconds, from one full board run on 12/7/2026.

| Terrain | Load map (4,096 AXI writes) | Hardware compute | Start to read-back done | Hardware total (load + start to read-back) | C on the ARM (`-O0`) | Math faster by | Overall faster by |
|---|---|---|---|---|---|---|---|
| flat | 1,752 | 105 (4,227 clocks) | 302 | 2,054 | 3,071 | 29× | 1.5× |
| ramp20 | 1,751 | 105 | 303 | 2,054 | 2,907 | 28× | 1.4× |
| rock | 1,751 | 105 | 302 | 2,053 | 3,103 | 30× | 1.5× |
| crater | 1,751 | 105 | 302 | 2,053 | 3,108 | 30× | 1.5× |
| wall | 1,752 | 105 | 302 | 2,054 | 3,080 | 29× | 1.5× |
| rough | 1,751 | 105 | 302 | 2,053 | 3,769 | 36× | 1.8× |

- **The hardware takes 105 microseconds per map, every terrain, every run.**
- **The math is 28 to 36 times faster** than the same math in C on the ARM.
- **Counting the load and the read-back, it is only 1.4 to 1.8 times faster.**

**The honest part.**

- Loading 4,096 heights over AXI4-Lite, one write at a time, is about **85%** of the hardware
  total. Each write takes about 428 nanoseconds, which is about 17 PL clocks. AXI4-Lite has
  no bursts.
- The C was built with no optimization (`-O0`), so the ARM could do better than these numbers.
- The C time moves a few percent from run to run. For example, the rough terrain measured
  3,755, 3,769 and 3,826 microseconds in three runs (the serial screenshot above is from a
  different run than the table). The hardware time did not change.
- So the math is fast and the bus is the bottleneck.

---

## 8. Project Demonstration

**Video:** https://youtu.be/6F-hKdgwXKI

The video shows the Zybo Z7-10 connected by one USB cable, the program being run from Vitis,
the six maps printing in the serial terminal, and the last line
`ALL TERRAINS BIT-EXACT (HW = C = Python)`.

| | |
|---|---|
| **Input** | Six stored 64 × 64 height maps (`sw/terrains.h`) and the four limits |
| **Output** | For each map: the hazard map as text (`.` `+` `#`), the compare result and the times |
| **Expected behaviour** | `0/256 words differ` for hardware and for C on every map, `4227 cycles = 105 us`, and the final BIT-EXACT line |

---

## 9. Repository Layout

```
README.md                  this report
RUN-ON-ZYBO.md             step-by-step instructions to rebuild and run on a Zynq board
images/                    screenshots and map pictures used in this report

src/hz_engine.v            the 3 x 3 hazard engine (the core of the project)
src/hz_axi.v               AXI4-Lite wrapper: 16 registers, the two memories, the engine inside

sim/tb_hz_tiny.v           4 x 4 hand tests of the engine (5 cases)
sim/tb_hz_full.v           64 x 64 test of the engine against the Python maps (6 terrains)
sim/tb_hz_axi.v            test of the whole peripheral through AXI4-Lite (6 terrains)
sim/grids_64.hex           the 6 terrains for simulation, made by the Python script
sim/golden_64.hex          the 6 correct maps for simulation, made by the Python script

python/make_terrain.py     the Python model: makes the terrains and the correct maps

sw/hz_main.c               the bare-metal C program for the ARM
sw/terrains.h              the 6 terrains and correct maps for C, made by the Python script

build/1_project.tcl        makes the Vivado project and the block design from scratch
build/2_bitstream.tcl      synthesis, implementation, bitstream, hardware export (.xsa), reports

vivado/                    the Vivado 2023.2 project (hz_final.xpr) and the exported hz_final.xsa
vitis/                     the Vitis Unified 2023.2 workspace: the platform and the application hz_app
```

---

## 10. How to Run

The full steps are in **[RUN-ON-ZYBO.md](RUN-ON-ZYBO.md)**. The short version:

1. Set the Zybo Z7-10 boot jumper `JP5` to **JTAG** and connect the micro-USB cable to `J12`.
2. In Vivado 2023.2, run `source build/1_project.tcl` and then `source build/2_bitstream.tcl`.
   Or skip this and use the `vivado/hz_final.xsa` that is already in the repository.
3. In Vitis Unified IDE 2023.2, make a platform from `hz_final.xsa` and a Hello World
   application, and replace its source with `sw/hz_main.c` and `sw/terrains.h`.
4. Open a serial terminal at 115200 baud and run the application.
5. The last line should be `ALL TERRAINS BIT-EXACT (HW = C = Python)`.

To run only the simulation: after `source build/1_project.tcl`, click Run Simulation, then
type `run all`. It should print `6 / 6 terrains PASS over AXI`.

---

## 11. Conclusion

**What works.**

- My own AXI4-Lite peripheral runs on the Zybo Z7-10 at 40 MHz with timing met.
- All 6 terrains are bit-exact on the board: hardware = C = Python.
- One map takes 105 microseconds and the design uses about 9% of the look-up tables.

**Challenges and what I learned.**

1. **Timing failed at 50 MHz.** Reading the critical path showed me the slow part was my own
   compare tree in stage 2, not the bus. I dropped the clock to 40 MHz.
2. **The timer said 0, and then it was 4 times off.** First the timer was never started.
   Then a macro was missing parentheses. I caught the second one because the numbers were
   impossible: start to read-back printed as less time than the compute inside it.
3. **The boot jumper.** With `JP5` on QSPI the factory demo fought my UART output. Moving it
   to JTAG fixed it.
4. **Fast math does not help much if getting the data in is slow.** The engine is 28 to 36
   times faster than C, but the map load over AXI4-Lite makes the whole thing only 1.4 to
   1.8 times faster.

**Known limitations.**

- The grid is loaded one height per AXI4-Lite write. That is the bottleneck.
- The software baseline was built at `-O0`.
- The four limits are placeholders, not real rover limits.
- Diagonal neighbours are treated the same as straight ones, even though they are farther
  away. That flags more squares, which is the safe direction.
- The test terrains are made by a script. They are not real terrain data.
- The route checker from my proposal's stretch goals was not built. Registers 0x30 to 0x3C
  are reserved for it and do nothing.

---

## 12. AI Use Statement

The ECE 520 syllabus requires AI help to be cited. This is what was and was not AI.

**In short:** I wrote `hz_engine.v` and the `tb_hz_tiny` testbench myself. Claude (Anthropic)
helped with the Python reference model, `tb_hz_full`, `tb_hz_axi`, `hz_axi.v`, the build
scripts, `hz_main.c` and the slides, and it drafted this README and the run instructions.

| File | Who wrote it |
|---|---|
| `src/hz_engine.v` | Me. I typed it myself, one piece at a time. The design (the 65 × 65 scan, the line buffers, the pipeline) and the starting module skeleton were planned with Claude, and it helped me work out the logic for several parts before I wrote them |
| `sim/tb_hz_tiny.v` | Me, with guidance from Claude on the test cases |
| `python/make_terrain.py` | Claude |
| `sim/tb_hz_full.v`, `sim/tb_hz_axi.v` | Claude |
| `src/hz_axi.v` | Claude, at my request. It follows the Vivado AXI4-Lite template from Lab 4 |
| `sw/hz_main.c` | Claude, at my request |
| `build/1_project.tcl`, `build/2_bitstream.tcl` | Claude |
| Presentation slides, this README, `RUN-ON-ZYBO.md` | Drafted by Claude. I reviewed and edited them |

The files written by Claude say so in a comment at the top. I built the project, ran the
simulations and ran the design on my own laptop and my own Zybo Z7-10.

---

## 13. References

1. A. Nanas, ECE 520/L System-on-Chip Design lectures and labs, California State University,
   Northridge, Fall 2026: Unit 4a "AXI Overview", Unit 4b "AXI Specification", and Lab 4
   "Custom AXI-Lite IP".
2. A. Nanas, "ECE 520/L Final Announcements" and "Final Project Guidelines", CSUN, Fall 2026.
3. AMD, *Zynq 7000 SoC Technical Reference Manual* (UG585): address map (`M_AXI_GP0`),
   global timer. https://docs.amd.com/r/en-US/ug585-zynq-7000-SoC-TRM
4. AMD, *Vivado Design Suite User Guide: Designing IP Subsystems Using IP Integrator* (UG994).
5. Xilinx, *7 Series FPGAs Memory Resources User Guide* (UG473), v1.14, 2019: block RAM.
6. Xilinx, *Vivado Design Suite User Guide: Synthesis* (UG901), v2022.2: RAM coding
   techniques and the `ram_style` attribute.
7. Xilinx, *UltraFast Design Methodology Guide for FPGAs and SoCs* (UG949), v2022.2: what
   "timing met" means (WNS and TNS).
8. Arm Ltd., *AMBA AXI and ACE Protocol Specification* (ARM IHI 0022H.c), 2021: AXI4-Lite.
9. S. B. Goldberg, M. W. Maimone and L. Matthies, "Stereo vision and rover navigation
   software for planetary exploration," *Proc. IEEE Aerospace Conf.*, 2002: the step hazard
   check. https://www-robotics.jpl.nasa.gov/media/documents/aero.pdf
10. Digilent, *Zybo Z7 Board Reference Manual*, rev. B, 2018: USB-UART and JTAG port, boot
    jumper `JP5`, UART settings.
11. B. Baas, "Verilog 5: Testing," course handout, University of California, Davis, 2022:
    golden reference models and bit-exact comparison.
    https://www.ece.ucdavis.edu/~bbaas/181/notes/Handout.verilog5.testing.pdf
12. Xilinx, embeddedsw standalone library (`xil_io.h`, timer headers).
    https://github.com/Xilinx/embeddedsw
13. Anthropic, Claude (AI assistant). Used as described in section 12.
