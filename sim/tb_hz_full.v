`timescale 1ns / 1ps
// tb_hz_full.v - 64x64 test of hz_engine against the Python golden maps (ECE 520 final project).
// AI assistance: written by Claude (Anthropic) for Andres Riano, 12/6/2026, from his tb_hz_tiny.v.
// Needs grids_64.hex and golden_64.hex (from python/make_terrain.py) in the simulation folder,
// or change the two paths below to full paths with forward slashes.
module tb_hz_full;
    localparam integer N   = 6;                       // number of terrains in the hex files
    localparam [15:0]  SC  = 17, SB = 30, RC = 40, RB = 80;   // ROVER thresholds (manual 1.2)

    reg clk = 0, rst_n = 0, start = 0;
    always #12.5 clk = ~clk;                          // 40 MHz, the same clock as the board (FCLK_CLK0)

    wire [11:0] grid_raddr;   reg [15:0] grid_rdata;
    wire        haz_we, busy, done;
    wire [7:0]  haz_waddr;    wire [31:0] haz_wdata;

    hz_engine #(.W(64), .H(64)) dut (
        .clk(clk), .rst_n(rst_n), .start(start),
        .slope_caut(SC), .slope_block(SB), .rough_caut(RC), .rough_block(RB),
        .grid_raddr(grid_raddr), .grid_rdata(grid_rdata),
        .haz_we(haz_we), .haz_waddr(haz_waddr), .haz_wdata(haz_wdata),
        .busy(busy), .done(done));

    reg [15:0] all_grids  [0:N*4096-1];               // every terrain, back to back
    reg [31:0] all_golden [0:N*256-1];
    reg [15:0] mem  [0:4095];                         // the grid BRAM model: 1-clock read, like grid_mem
    reg [31:0] got  [0:255];                          // what the engine wrote

    always @(posedge clk) begin
        grid_rdata <= mem[grid_raddr];
        if (haz_we) got[haz_waddr] <= haz_wdata;
    end

    integer n, i, bad, shown, passed = 0, writes, cyc;
    always @(posedge clk) if (haz_we) writes = writes + 1;

    initial begin
        $readmemh("grids_64.hex",  all_grids);
        $readmemh("golden_64.hex", all_golden);
        repeat (3) @(posedge clk);  rst_n = 1;
        for (n = 0; n < N; n = n + 1) begin
            for (i = 0; i < 4096; i = i + 1) mem[i] = all_grids[n*4096 + i];
            for (i = 0; i < 256;  i = i + 1) got[i] = 32'hDEADBEEF;    // so a missing write shows up
            writes = 0;
            @(negedge clk) start = 1;  @(negedge clk) start = 0;  cyc = 1;
            while (!done) begin @(posedge clk); cyc = cyc + 1; end
            @(posedge clk);                                            // let the last word land
            bad = 0;  shown = 0;
            for (i = 0; i < 256; i = i + 1)
                if (got[i] !== all_golden[n*256 + i]) begin
                    bad = bad + 1;
                    if (shown < 5) begin
                        $display("   word %0d: got %h expected %h", i, got[i], all_golden[n*256 + i]);
                        shown = shown + 1;
                    end
                end
            if (bad == 0 && writes == 256) begin
                passed = passed + 1;
                $display("PASS terrain %0d: 256/256 words, %0d clocks start->done", n, cyc);
            end else
                $display("FAIL terrain %0d: %0d words wrong, %0d writes (want 256)", n, bad, writes);
            repeat (2) @(posedge clk);
        end
        $display("%0d / %0d terrains PASS", passed, N);
        $finish;
    end
endmodule
