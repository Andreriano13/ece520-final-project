`timescale 1ns / 1ps
// tb_hz_tiny.v - 5 hand tests on a 4x4 grid (ECE 520 final project, Andres Riano)
module tb_hz_tiny;
    reg clk = 0, rst_n = 0, start = 0;
    always #5 clk = ~clk;                 // flips every 5 ns -> 10 ns period = 100 MHz

    reg  [15:0] mem [0:15];               // the fake memory: 16 heights (4 x 4)
    wire [3:0]  grid_raddr;
    reg  [15:0] grid_rdata;
    always @(posedge clk) grid_rdata <= mem[grid_raddr];   // answers 1 clock late, like real BRAM

    wire        haz_we, busy, done;
    wire        haz_waddr;                // only 1 bit when W = H = 4 (WAW = 1)
    wire [31:0] haz_wdata;

    hz_engine #(.W(4), .H(4)) dut (
        .clk(clk), .rst_n(rst_n), .start(start),
        .slope_caut(16'd10), .slope_block(16'd50), .rough_caut(16'd14), .rough_block(16'd80),
        .grid_raddr(grid_raddr), .grid_rdata(grid_rdata),
        .haz_we(haz_we), .haz_waddr(haz_waddr), .haz_wdata(haz_wdata),
        .busy(busy), .done(done));
        reg  [31:0] got;                      // the word the engine wrote
    reg  [31:0] expected [0:4];           // the 5 answers worked out by hand
    integer t, r, c, writes, clocks, passes;

    initial begin
        expected[0] = 32'h00000000;   // flat
        expected[1] = 32'h00151515;   // rock
        expected[2] = 32'h14141414;   // ramp across
        expected[3] = 32'h69696969;   // wall
        expected[4] = 32'h00555500;   // ramp down
        passes = 0;

        repeat (3) @(posedge clk);    // hold reset for 3 clocks
        rst_n = 1;                    // then let go

        for (t = 0; t < 5; t = t + 1) begin
            // 1. fill the fake memory with test t's grid
            for (r = 0; r < 4; r = r + 1)
                for (c = 0; c < 4; c = c + 1)
                    mem[r*4 + c] = (t==0) ? 100: 
                                   (t==1) ? ((r == 1 && c == 1) ? 130: 100) :
                                   (t==2) ? 100 + 7*c : 
                                   (t==3) ? 40*c : 100 + 7*r;

            // 2. press start for exactly one clock
            @(negedge clk) start = 1;
            @(negedge clk) start = 0;

            // 3. wait for done, catching every word the engine writes
            writes = 0;  clocks = 1;
            while (!done) begin
                @(posedge clk);
                clocks = clocks + 1;
                if (haz_we) begin got = haz_wdata; writes = writes + 1; end
            end

            // 4. compare with the hand answer
            if ((got == expected[t]) && (writes == 1)) begin
                passes = passes + 1;
                $display("PASS #%0d  got %h  (%0d clocks)", t, got, clocks);
            end else
                $display("FAIL #%0d  got %h  expected %h  writes=%0d", t, got, expected[t], writes);

            repeat (2) @(posedge clk);
        end
        $display("%0d / 5 PASS", passes);
        $finish;
    end
endmodule