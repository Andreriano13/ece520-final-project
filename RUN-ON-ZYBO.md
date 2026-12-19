# How to Run the Hazard-Map Accelerator on a Zybo Z7-10

ECE 520/L Final Project · Andres Riano · Fall 2026

This file is the instruction document: how to rebuild the project, run it on a Zynq board and
see the results. Each step is one action.

**Words used here:** PS = Processing System (the ARM side of the Zynq). PL = Programmable
Logic (the FPGA, Field-Programmable Gate Array, side). UART = Universal Asynchronous
Receiver-Transmitter (the serial port). JTAG = Joint Test Action Group (the programming
port). XSA = Xilinx Support Archive (the hardware file Vivado exports for Vitis).

---

## 0. Start here

**What you will see at the end:** six hazard maps printed in a serial terminal, each followed
by `BIT-EXACT`, and one last line:

```
ALL TERRAINS BIT-EXACT (HW = C = Python)
```

**Two ways to do it:**

| Way | Parts to do | Time |
|---|---|---|
| **Short:** use the hardware file that is already in the repository (`vivado/hz_final.xsa`) | 1, 2, 5, 6, 7 | about 15 minutes |
| **Full:** rebuild the hardware from the source files first | 1 to 7 | about 30 minutes, most of it waiting for the bitstream |

Part 4 (simulation) needs no board. Part 8 is a table of problems I hit and the fix for each.

---

## 1. What you need

| Item | Notes |
|---|---|
| Digilent **Zybo Z7-10** | The scripts are written for the Z7-10 (part `xc7z010clg400-1`) |
| One **micro-USB cable** | It programs the board and also carries the serial output |
| **Vivado 2023.2** | With the Digilent board files installed, so that "Zybo Z7-10" is in the board list |
| **Vitis Unified IDE 2023.2** | The new Unified IDE, **not** Vitis Classic |
| A **serial terminal** | PuTTY or Tera Term, for example |
| Git | To clone the repository |

No PMODs (peripheral modules), no extra wires and no SD card are needed.

---

## 2. Get the files

1. Open the repository page on GitHub.
2. Click the green **Code** button and copy the link.
3. Open a terminal in a folder with a **short path and no spaces**, for example `C:\ECE520`.
   Vitis has trouble with long paths.
4. Type `git clone` followed by the link you copied, and press Enter.
5. Type `cd` followed by the name of the new folder. This folder is called the **project
   folder** in the rest of this file.

---

## 3. Build the hardware in Vivado (full way only)

*Skip this part if you are using the `vivado/hz_final.xsa` that is already in the repository.*

*What this part does: it makes the Vivado project and the block design from the Verilog
files, builds the bitstream and exports the hardware file for Vitis. Note that step 3 makes
the project again from scratch and replaces the one in the `vivado` folder.*

1. Open **Vivado 2023.2**.
2. Click the **Tcl Console** tab at the bottom of the window.
3. Type `cd` followed by the path of the project folder with forward slashes, for example
   `cd C:/ECE520/ece520-final-project`, and press Enter.
4. Type `source build/1_project.tcl` and press Enter.
5. Wait about one minute.
   - If the last line is `PROJECT_OK ...`: the project and the block design are ready. Go on.
   - If it says `Zybo Z7-10 board files not found`: install the Digilent board files and
     start this part again.
6. Type `source build/2_bitstream.tcl` and press Enter.
7. Wait until it prints `DONE: ...`. This takes about 10 minutes.
   - If it prints `DONE`: the file `vivado/hz_final.xsa` is written. Go to step 11.
   - If it stops with an error that says `Spawn failed`: this happened on my laptop. Do
     steps 8 to 10 instead.
8. *(Only after `Spawn failed`.)* In the Flow Navigator on the left, click **Generate
   Bitstream**, click **Yes** and **OK**, and wait until it says the bitstream is done.
9. *(Only after `Spawn failed`.)* Click **File > Export > Export Hardware**, click **Next**,
   and choose **Include bitstream**.
10. *(Only after `Spawn failed`.)* Click **Next**, set the file name to `hz_final` and the
    folder to the `vivado` folder of the project, then click **Next** and **Finish**.
11. Check the timing: in the **Project Summary** window, find the **Timing** box.
    - It should show **Worst Negative Slack (WNS) 2.17 ns**, or very close to it. A positive
      number means timing is met.

**Messages you can ignore:** 4 critical warnings that say
`PCW_UIPARAM_DDR_DQS_TO_CLK_DELAY ... negative value`. They come from Digilent's Zybo board
preset and show up in every Zybo project.

**What the build should give** (my numbers): 1,613 LUTs (look-up tables), 1,062 flip-flops,
3 block RAM tiles, 0 DSP (digital signal processing) slices, WNS +2.170 ns at 40 MHz.

---

## 4. Run the simulation (optional, no board needed)

*What this part does: it runs the testbench that talks to my peripheral over AXI4-Lite
(Advanced eXtensible Interface, Lite version) the same way the C program does.*

1. Open the project: do Part 3 steps 1 to 5, or open `vivado/hz_final.xpr` in Vivado.
2. In the Flow Navigator, click **Run Simulation**, then **Run Behavioral Simulation**.
3. Wait until the waveform window opens. The top testbench is `tb_hz_axi`.
4. In the Tcl Console, type `run all` and press Enter.
5. Wait about one minute. The console should print this:

```
ID = 48415a01    OK
SLOPE_CAUT read-back = 17    OK
ID after a write = 48415a01 OK (RO)
GRID_ADDR after reset = 0    OK
terrain 0: CYCLES = 4227
PASS terrain 0 over AXI: 256/256
...
terrain 5: CYCLES = 4227
PASS terrain 5 over AXI: 256/256
6 / 6 terrains PASS over AXI
```

6. Close the simulation with the **X** on the blue SIMULATION bar.

**To run one of the other two testbenches:** in the Sources window, open **Simulation
Sources**, right-click `tb_hz_tiny` or `tb_hz_full`, click **Set as Top**, and run the
simulation again.

| Testbench | Should print |
|---|---|
| `tb_hz_tiny` | `5 / 5 PASS` |
| `tb_hz_full` | `6 / 6 terrains PASS` |
| `tb_hz_axi` | `6 / 6 terrains PASS over AXI` |

---

## 5. Set up the board

1. Find the blue jumper **JP5**, next to the label "ZYBO Z7". It has three positions: SD,
   QSPI and JTAG.
2. Put the jumper on **JTAG**.
   - Why: on QSPI the board starts its factory demo from flash memory, and the demo's text
     gets mixed into the serial output.
3. Check the power jumper **JP6** (near the power switch) is on **USB**.
4. Plug the micro-USB cable into the port **J12**, labelled **PROG UART**.
5. Plug the other end into the PC.
6. Slide the power switch to **ON**. The red LED **PGOOD** should light.

---

## 6. Build the software in Vitis Unified IDE 2023.2

*What this part does: it makes a platform from the hardware file, makes an application from
the Hello World template, and swaps in my C program. The repository also has my own
workspace in the `vitis` folder, but a Vitis workspace remembers the folder it was made in,
so a fresh workspace is the reliable way.*

**Platform**

1. Open **Vitis Unified IDE 2023.2**.
2. Click **Open Workspace**.
3. Make a **new, empty** folder with a short path, for example `C:\ECE520\hz_ws`, and select
   it.
   - Do not use a folder that Vitis Classic has opened before. It cannot be a Unified
     workspace.
4. Click **File > New Component > Platform**.
5. Type the name `hz_platform` and click **Next**.
6. Choose **Hardware Design**, click **Browse**, and select `vivado/hz_final.xsa` in the
   project folder. Click **Next**.
7. Set the operating system to **standalone** and the processor to **ps7_cortexa9_0**. Click
   **Next**, then **Finish**.
8. In the **Flow** panel at the bottom left, make sure the component is `hz_platform`, and
   click **Build**.
9. Wait until the build finishes with no errors.

**Application**

10. Click **View > Examples**.
11. Click **Hello World**, then click **Create Application Component from Template**.
12. Type the name `hz_app` and click **Next**.
13. Select the platform `hz_platform` and click **Next**.
14. Keep the domain `standalone_ps7_cortexa9_0`, click **Next**, then **Finish**.
15. In the component list on the left, open `hz_app`, then **Sources**, then **src**.
16. Right-click `helloworld.c` and click **Delete**.
    - Keep `platform.c` and `platform.h`. My program uses them.
17. Right-click the **src** folder, click **Import**, then **Files**.
18. Select `sw/hz_main.c` and `sw/terrains.h` from the project folder and confirm.
19. In the **Flow** panel, change the component to `hz_app` and click **Build**.
20. Wait until the build finishes with no errors.

---

## 7. Run it and read the result

**Open the serial terminal first, so no output is missed.**

1. On the PC, open **Device Manager** and look under **Ports (COM & LPT)** for
   **USB Serial Port (COMx)**. Write down the number. On my laptop it is COM5.
2. Open the serial terminal on that port with these settings: **115200 baud, 8 data bits, no
   parity, 1 stop bit**.
3. In Vitis, in the **Flow** panel with the component `hz_app`, click **Run**.
   - This programs the FPGA with the bitstream, sets up the processor and starts the program.
4. Watch the serial terminal. The whole run takes a few seconds.

**What you should see:**

```
=== ECE 520 hazard-map accelerator (Andres Riano) ===
ID = 0x48415a01 OK
thresholds: slope 17/30 mm, rough 40/80 mm (caution/blocked)

--- terrain 0: flat ---
................................................................
   (64 lines of 64 characters)
HW vs Python: 0/256 words differ | C vs Python: 0/256 differ  -> BIT-EXACT
load 1752 us | HW compute 4227 cycles = 105 us | HW start..read-back 302 us | SW compute 3071 us

--- terrain 1: ramp20 ---
   ...
--- terrain 5: rough ---
   ...

ALL TERRAINS BIT-EXACT (HW = C = Python)
```

**How to read it:**

| Line | Meaning |
|---|---|
| `ID = 0x48415a01 OK` | The C program found my peripheral at `0x43C0_0000`. The right bitstream is loaded |
| The map | One character per square: `.` SAFE, `+` CAUTION, `#` BLOCKED |
| `HW vs Python: 0/256 words differ` | The hardware result matches the Python model exactly |
| `C vs Python: 0/256 differ` | The C version of the rule matches the Python model exactly |
| `load ... us` | Time to write the 4,096 heights into the peripheral |
| `HW compute 4227 cycles = 105 us` | Clocks the engine needed, from the `CYCLES` register, at 40 MHz |
| `HW start..read-back` | Time from the START write until all 256 result words are read back |
| `SW compute` | Time for the same math in C on the ARM |

**What each map should look like:**

| Terrain | Expected map |
|---|---|
| `flat` | All `.` |
| `ramp20` | All `+` |
| `rock` | All `.` except one 3 × 3 block of `#` |
| `crater` | A round patch of `#` for the steep sides of the bowl, with a tiny spot of `.` and `+` at the very bottom where it flattens out, and `.` all around it |
| `wall` | A vertical strip of `+` two squares wide in the middle, `.` everywhere else |
| `rough` | A mix of `.`, `+` and `#` |

The load, read-back and hardware numbers should be the same as mine to within a few
microseconds. The `SW compute` number moves a few percent from run to run.

To run it again, click **Run** again.

---

## 8. If something goes wrong

| What you see | What it means | What to do |
|---|---|---|
| Extra text in the terminal, like `Zybo Z7-10 Rev. B Demo Image` | The board booted its factory demo | Put jumper JP5 on **JTAG** and switch the board off and on |
| Nothing in the terminal | Wrong COM port, or the terminal was opened after the run | Check the port in Device Manager, open the terminal, click **Run** again |
| `ID = 0x........ WRONG - check HZ_BASE / bitstream` | The FPGA does not hold this design, or the address is different | Open the block design, check in the **Address Editor** that `hz_axi_0` is at `0x43C0_0000`. If it is different, change `HZ_BASE` in `hz_main.c` and build again |
| Every time prints as `0 us` | The timer read is not the one in this repository | Use `sw/hz_main.c` from the repository. It starts the ARM global timer and reads it directly |
| Build error: `xtime_l.h: No such file` | An older copy of the C file | Use `sw/hz_main.c` from the repository. It includes `xiltimer.h` |
| Build error about two `main` functions | `helloworld.c` is still in the application | Delete `helloworld.c` (Part 6, step 16) |
| `invalid command name "ps7_init"` when you click Run | A known problem in Vitis 2023.2: the launch settings point at the wrong `.tcl` file | Open `launch.json` in the application's settings and set the PS init file to `ps7_init.tcl` |
| `Cannot halt processor core` | An old connection to the board is still open | Close Vitis and the serial terminal, switch the board off and on, and try again |
| `Spawn failed` from `build/2_bitstream.tcl` | Vivado could not start the build from the script on this PC | Use the buttons instead: Part 3, steps 8 to 10 |
| WNS is negative | Timing is not met | Check that `FCLK_CLK0` in the block design is **40 MHz**. At 50 MHz this design fails by about 1.5 ns |
| PGOOD LED is off | The board has no power | Check jumper JP6 is on USB, or use a wall supply with JP6 on WALL |

---

## 9. Make the test data again (optional)

The test terrains and the correct maps are already in the repository. To make them again:

1. Open a terminal in the project folder.
2. Type `python python/make_terrain.py` and press Enter.
3. It prints `OK` for 5 self-test lines and then writes `sim/grids_64.hex`,
   `sim/golden_64.hex` and `sw/terrains.h`.

The script needs only Python 3. It uses no extra packages.

---

*AI use: these instructions were drafted with Claude (Anthropic) from my build notes and my
board runs. The full AI use statement is in the README.*
