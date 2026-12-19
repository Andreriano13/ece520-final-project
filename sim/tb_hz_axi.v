`timescale 1ns / 1ps
// tb_hz_axi.v - drives hz_axi over AXI4-Lite exactly like the C program will (ECE 520 final project).
// AI assistance: written by Claude (Anthropic) for Andres Riano, 12/6/2026.
// Checks: ID, a register read-back, then for every terrain: load 4096 heights, START, poll DONE,
// read CYCLES and 256 HAZ_DATA words, compare with golden_64.hex.
module tb_hz_axi;
    localparam integer N = 6;
    reg clk = 0, rstn = 0;  always #12.5 clk = ~clk;    // 40 MHz
    reg  [5:0]  awaddr = 0, araddr = 0;  reg awvalid = 0, wvalid = 0, bready = 0, arvalid = 0, rready = 0;
    reg  [31:0] wdata = 0;  reg [3:0] wstrb = 4'hF;
    wire awready, wready, bvalid, arready, rvalid;  wire [1:0] bresp, rresp;  wire [31:0] rdata;

    hz_axi dut (.s_axi_aclk(clk), .s_axi_aresetn(rstn),
        .s_axi_awaddr(awaddr), .s_axi_awprot(3'd0), .s_axi_awvalid(awvalid), .s_axi_awready(awready),
        .s_axi_wdata(wdata), .s_axi_wstrb(wstrb), .s_axi_wvalid(wvalid), .s_axi_wready(wready),
        .s_axi_bresp(bresp), .s_axi_bvalid(bvalid), .s_axi_bready(bready),
        .s_axi_araddr(araddr), .s_axi_arprot(3'd0), .s_axi_arvalid(arvalid), .s_axi_arready(arready),
        .s_axi_rdata(rdata), .s_axi_rresp(rresp), .s_axi_rvalid(rvalid), .s_axi_rready(rready));

    task wr(input [5:0] a, input [31:0] d);          // like Xil_Out32
    begin
        @(negedge clk) awaddr = a; wdata = d; awvalid = 1; wvalid = 1; bready = 1;
        @(posedge clk); while (!(awready && wready)) @(posedge clk);
        @(negedge clk) awvalid = 0; wvalid = 0;
        while (!bvalid) @(posedge clk);
        @(negedge clk) bready = 0;
    end endtask
    task rd(input [5:0] a, output [31:0] d);         // like Xil_In32
    begin
        @(negedge clk) araddr = a; arvalid = 1; rready = 1;
        @(posedge clk); while (!arready) @(posedge clk);
        @(negedge clk) arvalid = 0;
        while (!rvalid) @(posedge clk);
        d = rdata;
        @(negedge clk) rready = 0;
    end endtask

    reg [15:0] grids  [0:N*4096-1];
    reg [31:0] golden [0:N*256-1];
    reg [31:0] v;  integer n, i, bad, ok = 0;

    initial begin
        $readmemh("grids_64.hex", grids);  $readmemh("golden_64.hex", golden);
        repeat (4) @(posedge clk);  rstn = 1;  repeat (2) @(posedge clk);
        rd(6'h00, v);  $display("ID = %h %s", v, (v == 32'h48415A01) ? "OK" : "WRONG");
        wr(6'h0C, 17); rd(6'h0C, v); $display("SLOPE_CAUT read-back = %0d %s", v, (v == 17) ? "OK" : "WRONG");
        wr(6'h00, 32'hFFFF_FFFF); rd(6'h00, v); $display("ID after a write = %h %s", v, (v == 32'h48415A01) ? "OK (RO)" : "WRONG");
        rd(6'h1C, v);  $display("GRID_ADDR after reset = %0d %s", v, (v == 0) ? "OK" : "WRONG");
        wr(6'h10, 30); wr(6'h14, 40); wr(6'h18, 80);                   // the other ROVER thresholds
        for (n = 0; n < N; n = n + 1) begin
            wr(6'h1C, 0);
            for (i = 0; i < 4096; i = i + 1) wr(6'h20, grids[n*4096 + i]);
            rd(6'h1C, v);  if (v != 0) $display("   GRID_ADDR after 4096 writes = %0d (wraps to 0 = OK)", v);
            rd(6'h08, v);  if (v[2]) $display("   WRONG: MAP_VALID still 1 after a grid write");
            wr(6'h04, 1);
            rd(6'h08, v);  while (!v[1]) rd(6'h08, v);
            if (v[2] !== 1'b1) $display("   WRONG: MAP_VALID not set after DONE");
            rd(6'h2C, v);  $display("terrain %0d: CYCLES = %0d", n, v);
            bad = 0;
            for (i = 0; i < 256; i = i + 1) begin
                wr(6'h24, i); rd(6'h28, v);
                if (v !== golden[n*256 + i]) begin
                    if (bad < 3) $display("   word %0d: got %h expected %h", i, v, golden[n*256 + i]);
                    bad = bad + 1;
                end
            end
            if (bad == 0) begin ok = ok + 1; $display("PASS terrain %0d over AXI: 256/256", n); end
            else $display("FAIL terrain %0d: %0d words wrong", n, bad);
        end
        $display("%0d / %0d terrains PASS over AXI", ok, N);
        $finish;
    end
endmodule
