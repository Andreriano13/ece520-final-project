`timescale 1ns / 1ps
// hz_axi.v - AXI4-Lite wrapper for hz_engine (ECE 520 final project, Andres Riano).
// 16 registers (manual 1.4). The bus handshake below follows the Vivado 2023.2 "Create and Package
// New IP" AXI4-Lite template (the same one as Lab 4), shortened.
// AI assistance: AXI handshake, register decode, memories and read mux by Claude (Anthropic), 12/6/2026.
// User logic GAPS A-C written by Andres Riano.
module hz_axi #(
    parameter integer C_S_AXI_DATA_WIDTH = 32,
    parameter integer C_S_AXI_ADDR_WIDTH = 6           // 16 registers x 4 bytes = 64 bytes
)(
    input  wire                              s_axi_aclk,
    input  wire                              s_axi_aresetn,
    input  wire [C_S_AXI_ADDR_WIDTH-1:0]     s_axi_awaddr,
    input  wire [2:0]                        s_axi_awprot,
    input  wire                              s_axi_awvalid,
    output reg                               s_axi_awready,
    input  wire [C_S_AXI_DATA_WIDTH-1:0]     s_axi_wdata,
    input  wire [(C_S_AXI_DATA_WIDTH/8)-1:0] s_axi_wstrb,
    input  wire                              s_axi_wvalid,
    output reg                               s_axi_wready,
    output wire [1:0]                        s_axi_bresp,
    output reg                               s_axi_bvalid,
    input  wire                              s_axi_bready,
    input  wire [C_S_AXI_ADDR_WIDTH-1:0]     s_axi_araddr,
    input  wire [2:0]                        s_axi_arprot,
    input  wire                              s_axi_arvalid,
    output reg                               s_axi_arready,
    output reg  [C_S_AXI_DATA_WIDTH-1:0]     s_axi_rdata,
    output wire [1:0]                        s_axi_rresp,
    output reg                               s_axi_rvalid,
    input  wire                              s_axi_rready
);
    localparam integer ADDR_LSB = 2;                 // 32-bit registers: byte address bits [1:0] unused
    localparam integer OPT_MEM_ADDR_BITS = 3;        // 4 bits pick one of 16 registers

    wire S_AXI_ACLK = s_axi_aclk, S_AXI_ARESETN = s_axi_aresetn;
    assign s_axi_bresp = 2'b00;                      // always OKAY
    assign s_axi_rresp = 2'b00;

    // ================= AXI4-Lite handshake (template) =================
    reg [C_S_AXI_ADDR_WIDTH-1:0] axi_awaddr, axi_araddr;
    reg aw_en;
    // write address + data accepted together, one transfer at a time
    always @(posedge S_AXI_ACLK) begin
        if (!S_AXI_ARESETN) begin
            s_axi_awready <= 0; s_axi_wready <= 0; s_axi_bvalid <= 0; aw_en <= 1; axi_awaddr <= 0;
        end else begin
            if (!s_axi_awready && s_axi_awvalid && s_axi_wvalid && aw_en) begin
                s_axi_awready <= 1; s_axi_wready <= 1; aw_en <= 0; axi_awaddr <= s_axi_awaddr;
            end else begin
                s_axi_awready <= 0; s_axi_wready <= 0;
            end
            if (s_axi_awready && s_axi_wready && !s_axi_bvalid) s_axi_bvalid <= 1;
            else if (s_axi_bvalid && s_axi_bready) begin s_axi_bvalid <= 0; aw_en <= 1; end
        end
    end
    // the clock where the write really happens (template name)
    wire slv_reg_wren = s_axi_awready && s_axi_wready;
    // read address accepted, data returned one clock later
    always @(posedge S_AXI_ACLK) begin
        if (!S_AXI_ARESETN) begin
            s_axi_arready <= 0; s_axi_rvalid <= 0; axi_araddr <= 0;
        end else begin
            if (!s_axi_arready && s_axi_arvalid && !s_axi_rvalid) begin
                s_axi_arready <= 1; axi_araddr <= s_axi_araddr;
            end else s_axi_arready <= 0;
            if (s_axi_arready && !s_axi_rvalid) s_axi_rvalid <= 1;
            else if (s_axi_rvalid && s_axi_rready) s_axi_rvalid <= 0;
        end
    end

    // ================= the RW registers (template write decode, only the true RW ones kept) =================
    reg [31:0] slv_reg3, slv_reg4, slv_reg5, slv_reg6, slv_reg9, slv_reg12, slv_reg13;
    wire [3:0] wr_sel = axi_awaddr[ADDR_LSB+OPT_MEM_ADDR_BITS:ADDR_LSB];
    // only full 32-bit writes count (Xil_Out32 always sends WSTRB = 4'b1111)
    wire       full_wr = slv_reg_wren && (s_axi_wstrb == 4'hF);
    always @(posedge S_AXI_ACLK) begin
        if (!S_AXI_ARESETN) begin
            slv_reg3 <= 0; slv_reg4 <= 0; slv_reg5 <= 0; slv_reg6 <= 0; slv_reg9 <= 0; slv_reg12 <= 0; slv_reg13 <= 0;
        end else if (full_wr) begin
            case (wr_sel)
                4'h3: slv_reg3  <= s_axi_wdata;   // SLOPE_CAUT
                4'h4: slv_reg4  <= s_axi_wdata;   // SLOPE_BLOCK
                4'h5: slv_reg5  <= s_axi_wdata;   // ROUGH_CAUT
                4'h6: slv_reg6  <= s_axi_wdata;   // ROUGH_BLOCK
                4'h9: slv_reg9  <= s_axi_wdata;   // HAZ_ADDR
                4'hC: slv_reg12 <= s_axi_wdata;   // ROUTE_A (stretch)
                4'hD: slv_reg13 <= s_axi_wdata;   // ROUTE_B (stretch)
                default: ;                        // RO / WO offsets: no storage, writes do nothing
            endcase
        end
    end

    // ================= user logic: hazard-map IP (manual Step 3) =================
    localparam [3:0] R_ID=4'h0, R_CTRL=4'h1, R_STATUS=4'h2, R_SC=4'h3, R_SB=4'h4, R_RC=4'h5,
                     R_RB=4'h6, R_GADDR=4'h7, R_GDATA=4'h8, R_HADDR=4'h9, R_HDATA=4'hA,
                     R_CYC=4'hB, R_RA=4'hC, R_RB2=4'hD, R_RRES=4'hE;

    reg         start_pulse;
    reg  [11:0] grid_addr;                 // GRID_ADDR, auto-increments
    reg         grid_we;  reg [11:0] grid_waddr;  reg [15:0] grid_wdata;
    reg         done_sticky, map_valid;
    reg  [31:0] cycles;
    wire        eng_busy, eng_done, haz_we;
    wire [11:0] eng_raddr;  wire [7:0] haz_waddr;  wire [31:0] haz_wdata;
    reg  [15:0] grid_rdata;  reg [31:0] haz_rdata;

    always @(posedge S_AXI_ACLK) begin
        if (!S_AXI_ARESETN) begin
            start_pulse <= 0; grid_addr <= 0; grid_we <= 0; done_sticky <= 0; map_valid <= 0; cycles <= 0;
        end else begin
            start_pulse <= full_wr && (wr_sel == R_CTRL) && s_axi_wdata[0];
            // GAP A: GRID writes. Use full_wr (not slv_reg_wren) for every decode.
            //   - grid_we is a 1-clock pulse: set it to 0 every clock first, then:
            //   - GRID_DATA write (wr_sel == R_GDATA) -> grid_we = 1, grid_waddr = grid_addr,
            //     grid_wdata = s_axi_wdata[15:0], grid_addr = grid_addr + 1   (auto-increment)
            //   - else GRID_ADDR write (wr_sel == R_GADDR) -> grid_addr = s_axi_wdata[11:0]
            /* insert your code here */

            // GAP B: the two status flags.
            //   - done_sticky: cleared by start_pulse, else set by eng_done
            //   - map_valid:   cleared by start_pulse OR a full_wr to GRID_DATA or to any of the
            //                  4 thresholds (R_SC, R_SB, R_RC, R_RB); else set by eng_done
            /* insert your code here */

            // GAP C: cycles = 0 on start_pulse, else +1 while eng_busy (holds when the engine stops)
            /* insert your code here */
        end
    end

    // memories: plain arrays with a clocked read -> Vivado infers BRAM
    (* ram_style = "block" *) reg [15:0] grid_mem [0:4095];
    (* ram_style = "block" *) reg [31:0] haz_mem  [0:255];
    always @(posedge S_AXI_ACLK) begin
        if (grid_we) grid_mem[grid_waddr] <= grid_wdata;
        grid_rdata <= grid_mem[eng_raddr];
        if (haz_we)  haz_mem[haz_waddr] <= haz_wdata;
        haz_rdata  <= haz_mem[slv_reg9[7:0]];          // HAZ_ADDR is plain slv_reg9
    end

    hz_engine #(.W(64), .H(64)) u_engine (
        .clk(S_AXI_ACLK), .rst_n(S_AXI_ARESETN), .start(start_pulse),
        .slope_caut(slv_reg3[15:0]), .slope_block(slv_reg4[15:0]),
        .rough_caut(slv_reg5[15:0]), .rough_block(slv_reg6[15:0]),
        .grid_raddr(eng_raddr), .grid_rdata(grid_rdata),
        .haz_we(haz_we), .haz_waddr(haz_waddr), .haz_wdata(haz_wdata),
        .busy(eng_busy), .done(eng_done));

    // ================= read mux (manual 1.4) =================
    wire [3:0] rd_sel = axi_araddr[ADDR_LSB+OPT_MEM_ADDR_BITS:ADDR_LSB];
    always @(posedge S_AXI_ACLK) begin
        if (s_axi_arready && !s_axi_rvalid) begin
            case (rd_sel)
                R_ID:     s_axi_rdata <= 32'h4841_5A01;                       // "HAZ" + version 1
                R_STATUS: s_axi_rdata <= {27'd0, 1'b0, 1'b0, map_valid, done_sticky, eng_busy};
                R_SC:     s_axi_rdata <= slv_reg3;
                R_SB:     s_axi_rdata <= slv_reg4;
                R_RC:     s_axi_rdata <= slv_reg5;
                R_RB:     s_axi_rdata <= slv_reg6;
                R_GADDR:  s_axi_rdata <= {20'd0, grid_addr};
                R_HADDR:  s_axi_rdata <= slv_reg9;
                R_HDATA:  s_axi_rdata <= haz_rdata;
                R_CYC:    s_axi_rdata <= cycles;
                R_RA:     s_axi_rdata <= slv_reg12;
                R_RB2:    s_axi_rdata <= slv_reg13;
                default:  s_axi_rdata <= 32'd0;                               // CTRL, GRID_DATA (WO), ROUTE_RESULT, reserved
            endcase
        end
    end
endmodule
