// hz_main.c - ECE 520 final project: drive hz_axi from the ARM, check bit-exact, time it.
// AI assistance: main(), timing and printing scaffold by Claude (Anthropic), 12/6/2026.
// GAPS D-H also by Claude at his request (12/6, time pressure); he studies them before 12/18.
#include <stdint.h>
#include "platform.h"
#include "xil_printf.h"
#include "xil_io.h"
#include "xiltimer.h"           // ARM global timer: XTime_GetTime(), COUNTS_PER_SECOND (Vitis Unified 2023.2: xtime_l.h is gone)
#include "terrains.h"           // made by python/make_terrain.py

#define HZ_BASE      (0x43C00000)        // CHECK the Address Editor in the block design
#define HZ_ID        (HZ_BASE + 0x00)
#define HZ_CTRL      (HZ_BASE + 0x04)
#define HZ_STATUS    (HZ_BASE + 0x08)
#define HZ_SC        (HZ_BASE + 0x0C)
#define HZ_SB        (HZ_BASE + 0x10)
#define HZ_RC        (HZ_BASE + 0x14)
#define HZ_RB        (HZ_BASE + 0x18)
#define HZ_GRID_ADDR (HZ_BASE + 0x1C)
#define HZ_GRID_DATA (HZ_BASE + 0x20)
#define HZ_HAZ_ADDR  (HZ_BASE + 0x24)
#define HZ_HAZ_DATA  (HZ_BASE + 0x28)
#define HZ_CYCLES    (HZ_BASE + 0x2C)
#define DONE_BIT     (1u << 1)
#define HZ_CLOCK_HZ  40000000u           // FCLK_CLK0 in the block design (40 MHz: 50 missed timing)

#define GT_LO        (0xF8F00200u)       // ARM global timer: 64-bit up-counter, CPU clock / 2 (= COUNTS_PER_SECOND)
#define GT_HI        (0xF8F00204u)
#define GT_CTRL      (0xF8F00208u)       // bit 0 = timer enable

// Read the global timer directly. (Vitis Unified's XTime_GetTime() reads the SCU private timer,
// which was never started here, so every time came out 0 us on the board, 12/7.)
static XTime gt_now(void) {
    uint32_t hi, lo;
    do { hi = Xil_In32(GT_HI); lo = Xil_In32(GT_LO); } while (hi != Xil_In32(GT_HI));   // no torn read
    return ((XTime)hi << 32) | lo;
}

static uint32_t us(XTime t0, XTime t1) {  // 64-bit math, then cast: xil_printf has no %llu
    return (uint32_t)((t1 - t0) * 1000000ULL / (COUNTS_PER_SECOND));   // parens: the macro is "FREQ/2" with none
}

static void hz_load(const uint16_t *g) {
    // GAP D: write 0 to HZ_GRID_ADDR, then 4096 writes of g[i] to HZ_GRID_DATA (it auto-increments).
    //        Use Xil_Out32(address, value).
    Xil_Out32(HZ_GRID_ADDR, 0);
    for (int i = 0; i < 4096; i++)
        Xil_Out32(HZ_GRID_DATA, g[i]);
}

static void hz_run(void) {
    // GAP E: write 1 to HZ_CTRL (START), then loop reading HZ_STATUS with Xil_In32
    //        until (status & DONE_BIT) is not 0.
    Xil_Out32(HZ_CTRL, 1);
    while ((Xil_In32(HZ_STATUS) & DONE_BIT) == 0)
        ;
}

static void hz_read(uint32_t *words) {
    // GAP F: for w = 0..255: write w to HZ_HAZ_ADDR, then words[w] = Xil_In32(HZ_HAZ_DATA).
    for (int w = 0; w < 256; w++) {
        Xil_Out32(HZ_HAZ_ADDR, w);
        words[w] = Xil_In32(HZ_HAZ_DATA);
    }
}

static void c_reference(const uint16_t *g, uint16_t sc, uint16_t sb, uint16_t rc, uint16_t rb,
                        uint32_t *words) {
    // GAP G: the section 1.1 rules, same loops as hazard() in make_terrain.py:
    //   for every cell (r, c) of the 64x64 grid (index r*64 + c):
    //     centre = g[r*64 + c];  look at rows r-1..r+1 and cols c-1..c+1, skip cells outside 0..63
    //     slope = largest |h - centre|   (careful: uint16 subtraction; compare first, then subtract)
    //     rough = max(window) - min(window)
    //     code  = 2 if slope >= sb or rough >= rb; else 1 if slope >= sc or rough >= rc; else 0
    //   then pack: words[cell / 16] |= code << (2 * (cell % 16))   (clear words[] to 0 first!)
    for (int w = 0; w < 256; w++) words[w] = 0;
    for (int r = 0; r < 64; r++) {
        for (int c = 0; c < 64; c++) {
            uint16_t centre = g[r * 64 + c];
            uint16_t slope = 0, hi = centre, lo = centre;
            for (int rr = r - 1; rr <= r + 1; rr++) {
                for (int cc = c - 1; cc <= c + 1; cc++) {
                    if (rr < 0 || rr > 63 || cc < 0 || cc > 63) continue;   // outside the grid
                    uint16_t v = g[rr * 64 + cc];
                    uint16_t d = (v > centre) ? (uint16_t)(v - centre) : (uint16_t)(centre - v);
                    if (d > slope) slope = d;
                    if (v > hi) hi = v;
                    if (v < lo) lo = v;
                }
            }
            uint16_t rough = hi - lo;
            uint32_t code;
            if (slope >= sb || rough >= rb)      code = 2;
            else if (slope >= sc || rough >= rc) code = 1;
            else                                 code = 0;
            int cell = r * 64 + c;
            words[cell / 16] |= code << (2 * (cell % 16));
        }
    }
}

static void print_map(const uint32_t *words) {
    // GAP H: 64 lines of 64 characters: '.' SAFE, '+' CAUTION, '#' BLOCKED.
    //        code of cell = (words[cell / 16] >> (2 * (cell % 16))) & 3.  End each line with "\r\n".
    for (int r = 0; r < 64; r++) {
        char line[65];
        for (int c = 0; c < 64; c++) {
            int cell = r * 64 + c;
            uint32_t code = (words[cell / 16] >> (2 * (cell % 16))) & 3;
            line[c] = (code == 2) ? '#' : (code == 1) ? '+' : '.';
        }
        line[64] = 0;
        xil_printf("%s\r\n", line);
    }
}

static int count_diff(const uint32_t *a, const uint32_t *b) {
    int n = 0;
    for (int w = 0; w < 256; w++) if (a[w] != b[w]) n++;
    return n;
}

int main(void) {
    static uint32_t hw[256], sw[256];
    XTime t0, t1, t2, t3, t4;

    init_platform();
    Xil_Out32(GT_CTRL, Xil_In32(GT_CTRL) | 1u);           // start the global timer
    xil_printf("\r\n=== ECE 520 hazard-map accelerator (Andres Riano) ===\r\n");

    uint32_t id = Xil_In32(HZ_ID);
    xil_printf("ID = 0x%08x %s\r\n", id, (id == 0x48415A01u) ? "OK" : "WRONG - check HZ_BASE / bitstream");
    if (id != 0x48415A01u) { cleanup_platform(); return 1; }

    Xil_Out32(HZ_SC, TH_SLOPE_CAUT);  Xil_Out32(HZ_SB, TH_SLOPE_BLOCK);
    Xil_Out32(HZ_RC, TH_ROUGH_CAUT);  Xil_Out32(HZ_RB, TH_ROUGH_BLOCK);
    xil_printf("thresholds: slope %d/%d mm, rough %d/%d mm (caution/blocked)\r\n",
               TH_SLOPE_CAUT, TH_SLOPE_BLOCK, TH_ROUGH_CAUT, TH_ROUGH_BLOCK);

    int all_ok = 1;
    for (int n = 0; n < N_TERRAINS; n++) {
        t0 = gt_now();  hz_load(terrain_grid[n]);  t1 = gt_now();
        hz_run();                                        // t1 = right before START
        uint32_t cyc = Xil_In32(HZ_CYCLES);
        hz_read(hw);                                     t2 = gt_now();
        t3 = gt_now();
        c_reference(terrain_grid[n], TH_SLOPE_CAUT, TH_SLOPE_BLOCK, TH_ROUGH_CAUT, TH_ROUGH_BLOCK, sw);
        t4 = gt_now();

        int bad_hw = count_diff(hw, terrain_golden[n]);  // HW vs Python
        int bad_sw = count_diff(sw, terrain_golden[n]);  // C   vs Python
        uint32_t hw_us = (uint32_t)((uint64_t)cyc * 1000000ULL / HZ_CLOCK_HZ);
        xil_printf("\r\n--- terrain %d: %s ---\r\n", n, terrain_name[n]);
        print_map(hw);
        xil_printf("HW vs Python: %d/256 words differ | C vs Python: %d/256 differ  -> %s\r\n",
                   bad_hw, bad_sw, (bad_hw == 0 && bad_sw == 0) ? "BIT-EXACT" : "MISMATCH");
        xil_printf("load %d us | HW compute %d cycles = %d us | HW start..read-back %d us | SW compute %d us\r\n",
                   us(t0, t1), cyc, hw_us, us(t1, t2), us(t3, t4));
        if (bad_hw || bad_sw) all_ok = 0;
    }
    xil_printf("\r\n%s\r\n", all_ok ? "ALL TERRAINS BIT-EXACT (HW = C = Python)" : "SOME TERRAINS MISMATCH");
    cleanup_platform();
    return 0;
}
