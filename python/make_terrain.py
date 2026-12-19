# make_terrain.py - ECE 520 final project: the "referee".
# Makes 64x64 test terrains, computes the correct hazard map by the section 1.1 rules,
# and writes the files the testbench (sim/) and the C program (sw/) use.
# AI assistance: written by Claude (Anthropic) for Andres Riano, 12/6/2026. Cited in README + slides.
#
# Run from the project folder:   python python/make_terrain.py
# Writes: sim/grids_64.hex, sim/golden_64.hex, sw/terrains.h
import os, math, random

W = H = 64
TINY  = dict(sc=10, sb=50, rc=14, rb=80)     # the 4x4 hand tests (Step 1)
ROVER = dict(sc=17, sb=30, rc=40, rb=80)     # placeholder rover limits: 15 deg / 25 deg at 64 mm cells

# ---------------- the rule (section 1.1), plain loops so it reads like the rule ----------------
def hazard(grid, th):
    """grid = list of rows. Returns a list of codes in row-major order (0 SAFE, 1 CAUTION, 2 BLOCKED)."""
    h, w = len(grid), len(grid[0])
    codes = []
    for r in range(h):
        for c in range(w):
            centre = grid[r][c]
            window = []                       # every cell r-1..r+1, c-1..c+1 that is INSIDE the grid
            for rr in range(r - 1, r + 2):
                for cc in range(c - 1, c + 2):
                    if 0 <= rr < h and 0 <= cc < w:
                        window.append(grid[rr][cc])
            slope = max(abs(v - centre) for v in window)   # largest |neighbour - centre|
            rough = max(window) - min(window)              # max - min, centre included
            if slope >= th['sb'] or rough >= th['rb']:
                codes.append(2)
            elif slope >= th['sc'] or rough >= th['rc']:
                codes.append(1)
            else:
                codes.append(0)
    return codes

def pack(codes):
    """16 codes per 32-bit word; cell k of the word sits at bits [2k+1:2k]."""
    words = []
    for i in range(0, len(codes), 16):
        word = 0
        for k in range(16):
            word |= codes[i + k] << (2 * k)
        words.append(word)
    return words

# ---------------- self test: Python must agree with the 5 hand words ----------------
def self_test():
    tiny = [
        [[100] * 4 for r in range(4)],                                          # 0 flat
        [[130 if (r == 1 and c == 1) else 100 for c in range(4)] for r in range(4)],  # 1 rock
        [[100 + 7 * c for c in range(4)] for r in range(4)],                    # 2 ramp across
        [[40 * c for c in range(4)] for r in range(4)],                         # 3 wall
        [[100 + 7 * r for c in range(4)] for r in range(4)],                    # 4 ramp down
    ]
    want = [0x00000000, 0x00151515, 0x14141414, 0x69696969, 0x00555500]
    got = [pack(hazard(g, TINY))[0] for g in tiny]
    for i, (g, e) in enumerate(zip(got, want)):
        print(f"  self-test #{i}: got 0x{g:08X}  expected 0x{e:08X}  {'OK' if g == e else 'WRONG'}")
    assert got == want, "Python does not match the hand words - fix hazard() before trusting it"

# ---------------- 64x64 terrains, heights in mm (base 10,000 so craters never go negative) ----------------
BASE = 10000
def flat():
    return [[BASE] * W for r in range(H)]

def ramp(deg):
    rise = round(64 * math.tan(math.radians(deg)))          # mm per 64 mm cell (20 deg -> 23)
    return [[BASE + rise * c for c in range(W)] for r in range(H)]

def rock(r0, c0, height_mm):
    g = flat(); g[r0][c0] += height_mm; return g

def crater(r0, c0, radius, depth_mm):
    g = flat()
    for r in range(H):
        for c in range(W):
            d = math.hypot(r - r0, c - c0)
            if d < radius:
                g[r][c] -= round(depth_mm * (1 - (d / radius) ** 2))   # bowl shape
    return g

def step_wall(col, height_mm):
    return [[BASE + (height_mm if c >= col else 0) for c in range(W)] for r in range(H)]

def random_rough(seed, amplitude_mm):
    rnd = random.Random(seed)
    return [[BASE + rnd.randint(0, amplitude_mm) for c in range(W)] for r in range(H)]

TERRAINS = [                       # (name, grid). Predict each map BEFORE you run it.
    ("flat",    flat()),                      # all SAFE
    ("ramp20",  ramp(20)),                    # 23 mm/cell: slope 23 >= 17 -> CAUTION everywhere
    ("rock",    rock(20, 30, 100)),           # one 100 mm rock: its 3x3 BLOCKED, rest SAFE
    ("crater",  crater(40, 20, 8, 400)),      # 400 mm deep bowl, radius 8 cells
    ("wall",    step_wall(32, 25)),           # 25 mm step at column 32: CAUTION band 2 cells wide
    ("rough",   random_rough(520, 40)),       # random 0..40 mm bumps
]

# ---------------- writers ----------------
def write_hex(path, values, digits):
    with open(path, "w") as f:
        for v in values:
            f.write(f"{v:0{digits}X}\n")

def write_c_header(path, items):
    with open(path, "w") as f:
        f.write("// terrains.h - made by python/make_terrain.py. Do not edit by hand.\n")
        f.write("#ifndef TERRAINS_H\n#define TERRAINS_H\n#include <stdint.h>\n\n")
        f.write(f"#define N_TERRAINS {len(items)}\n")
        f.write(f"#define TH_SLOPE_CAUT {ROVER['sc']}\n#define TH_SLOPE_BLOCK {ROVER['sb']}\n")
        f.write(f"#define TH_ROUGH_CAUT {ROVER['rc']}\n#define TH_ROUGH_BLOCK {ROVER['rb']}\n\n")
        for name, grid, words in items:
            flat_g = [v for row in grid for v in row]
            f.write(f"static const uint16_t {name}_grid[4096] = {{\n")
            for i in range(0, 4096, 16):
                f.write("  " + ", ".join(str(v) for v in flat_g[i:i + 16]) + ",\n")
            f.write("};\n")
            f.write(f"static const uint32_t {name}_golden[256] = {{\n")
            for i in range(0, 256, 8):
                f.write("  " + ", ".join(f"0x{w:08X}u" for w in words[i:i + 8]) + ",\n")
            f.write("};\n\n")
        f.write("static const char *const terrain_name[N_TERRAINS] = { "
                + ", ".join(f'"{n}"' for n, _, _ in items) + " };\n")
        f.write("static const uint16_t *const terrain_grid[N_TERRAINS] = { "
                + ", ".join(f"{n}_grid" for n, _, _ in items) + " };\n")
        f.write("static const uint32_t *const terrain_golden[N_TERRAINS] = { "
                + ", ".join(f"{n}_golden" for n, _, _ in items) + " };\n")
        f.write("\n#endif\n")

def show(name, codes):
    print(f"\n{name}: SAFE {codes.count(0)}, CAUTION {codes.count(1)}, BLOCKED {codes.count(2)}")
    for r in range(0, H, 4):          # every 4th row, to keep the print short
        print("  " + "".join(".+#"[codes[r * W + c]] for c in range(W)))

def main():
    self_test()
    here = os.path.dirname(os.path.abspath(__file__))
    root = os.path.dirname(here)
    os.makedirs(os.path.join(root, "sim"), exist_ok=True)
    os.makedirs(os.path.join(root, "sw"), exist_ok=True)
    items, all_grid, all_gold = [], [], []
    for name, grid in TERRAINS:
        assert all(0 <= v <= 65535 for row in grid for v in row), name
        codes = hazard(grid, ROVER)
        words = pack(codes)
        show(name, codes)
        items.append((name, grid, words))
        all_grid += [v for row in grid for v in row]
        all_gold += words
    write_hex(os.path.join(root, "sim", "grids_64.hex"), all_grid, 4)
    write_hex(os.path.join(root, "sim", "golden_64.hex"), all_gold, 8)
    write_c_header(os.path.join(root, "sw", "terrains.h"), items)
    print(f"\nwrote {len(items)} terrains: sim/grids_64.hex, sim/golden_64.hex, sw/terrains.h")

if __name__ == "__main__":
    main()
