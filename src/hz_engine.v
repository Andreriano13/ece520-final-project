`timescale 1ns / 1ps
// hz_engine.v - 3x3 hazard-map engine (ECE 520 final project, Andres Riano)
module hz_engine #(
    parameter integer W   = 64,
    parameter integer H   = 64,
    parameter integer AW  = $clog2(W*H),
    parameter integer WAW = (AW > 4) ? AW - 4 : 1,
    parameter integer CW  = $clog2(W+1),
    parameter integer RW  = $clog2(H+1)
)(
    input  wire           clk,
    input  wire           rst_n,
    input  wire           start,
    input  wire [15:0]    slope_caut, slope_block, rough_caut, rough_block,
    output wire [AW-1:0]  grid_raddr,
    input  wire [15:0]    grid_rdata,
    output reg            haz_we,
    output reg  [WAW-1:0] haz_waddr,
    output reg  [31:0]    haz_wdata,
    output reg            busy,
    output reg            done
    );
        reg [RW-1:0] rin0;  reg [CW-1:0] cin0;  reg live0;
    assign grid_raddr = ((rin0 < H) && (cin0 < W))? rin0*W + cin0: 0 ;
    
    // stage 1: when data arrives, the line buffers, and the window shifts
    reg [RW-1:0] rin1; reg[CW-1:0] cin1; reg live1;
    reg [15:0] lb1 [0:W-1]; //shelf one row up4
    reg [15:0] lb2 [0:W-1]; //shelf two rows up
    wire    in_col = (cin1 < W);
    wire [15:0] col_top = (in_col) ? lb2[cin1] : 0;
    wire [15:0] col_mid = (in_col) ? lb1[cin1] : 0;
    wire [15:0] col_bot = (in_col && (rin1 < H)) ? grid_rdata : 0;
    reg [15:0] wt [0:2], wm[0:2], wb [0:2]; //the  3x3 window, so top, middle, bottom rows
    
    //stage 2: completing the window
    reg [RW-1:0] rin2; reg [CW-1:0] cin2; reg live2;
    wire emit = live2 && (rin2 != 0) && (cin2 != 0);
    wire up_ok = (rin2 != 1), dn_ok = (rin2 != H);
    wire lf_ok = (cin2 != 1), rt_ok = (cin2 != W);
    wire [15:0] ctr = wm[1];
    wire [15:0] n_ul = (up_ok && lf_ok) ? wt[0]: ctr;
    wire [15:0] n_u = (up_ok) ? wt[1] : ctr;
    wire [15:0] n_ur = (up_ok && rt_ok) ? wt[2] : ctr;
    wire [15:0] n_l = (lf_ok) ? wm[0] : ctr;
    wire [15:0] n_r = (rt_ok) ? wm[2] : ctr;
    wire [15:0] n_dl = (dn_ok && lf_ok) ? wb[0] : ctr;
    wire [15:0] n_d = (dn_ok) ? wb[1] : ctr;
    wire [15:0] n_dr = (dn_ok && rt_ok) ? wb[2] : ctr;
    
   function [15:0] absdiff(input[15:0] a, input[15:0] b);
        absdiff = (a > b) ? (a - b) : (b - a);
   endfunction 
   function [15:0] max2(input [15:0] a, input [15:0] b); 
        max2 = (a > b) ? a : b;
   endfunction 
   function [15:0] min2(input [15:0] a, input [15:0] b); 
        min2 = (a < b) ? a : b;
   endfunction 
   // slope = the biggest jump from the center, 3-level max tree
    wire [15:0] slope = max2(
        max2( max2(absdiff(n_ul,ctr), absdiff(n_u,ctr)),  
        max2(absdiff(n_ur,ctr), absdiff(n_l,ctr)) ),   // left half
        
        max2( max2(absdiff(n_r,ctr),  absdiff(n_dl,ctr)), 
        max2(absdiff(n_d,ctr),  absdiff(n_dr,ctr)) )    // right half
    );
    //Roughness: the 9 maximum values - the 9 minimum values 
    wire [15:0] wmax = max2(ctr, max2(max2(max2(n_ul,n_u),max2(n_ur, n_l)), //left max
                                      max2(max2(n_r,n_dl),max2(n_d,n_dr)) ));//right max
    
    wire [15:0] wmin = min2(ctr, min2(min2(min2(n_ul,n_u),min2(n_ur, n_l)), //left min
                                      min2(min2(n_r,n_dl),min2(n_d,n_dr)) ));//right min
    wire [15:0] rough = wmax - wmin;
    
    //hazard code:
    wire [1:0]  code  = (slope >= slope_block || rough >= rough_block) ? 2'd2 :
                        (slope >= slope_caut || rough >= rough_caut) ? 2'd1 : 2'd0;
    
    reg [31:0]   pack;      // collects 16 codes (2 bits each) before one write
    reg [AW-1:0] out_idx;   // which cell is coming out now (0 .. 4095)

    always @(posedge clk) begin
        haz_we <= 1'b0;  done <= 1'b0;// default: both pulse for one clock only
        if (!rst_n) 
        begin
            rin0 <= 0; cin0 <= 0; live0 <= 0; live1 <= 0; live2 <= 0;
            busy <= 0; out_idx <= 0; pack <= 0;
        end else 
        begin
            // stage 0: the counter that walks the grid:
            if (start && !busy) begin
                rin0 <= 0; cin0 <= 0; live0 <= 1; busy <= 1; out_idx <= 0;
            end 
            else if (live0) begin
                if (rin0 == H && cin0 == W)
                live0 <= 0;   
            else if (cin0 == W) begin
                cin0 <= 0; rin0 <= rin0 + 1;    
                end else
                cin0 <= cin0 + 1;
            end
            //stage 1: slide the window, update the shelves 
            rin1 <= rin0;  cin1 <= cin0;  live1 <= live0;
            if (live1) begin
                wt[0] <= wt[1];  wt[1] <= wt[2];  wt[2] <= col_top;
                wm[0] <= wm[1];  wm[1] <= wm[2];  wm[2] <= col_mid;
                wb[0] <= wb[1];  wb[1] <= wb[2];  wb[2] <= col_bot;
            if (in_col) begin
                lb2[cin1] <= lb1[cin1];   // carton 1's egg moves down to carton 2
                lb1[cin1] <= col_bot;     // the new egg goes into carton 1
                end
            end

            //stage 2: pack the code, write every 16th
            rin2 <= rin1;  cin2 <= cin1;  live2 <= live1;
            if (emit) begin
                pack <= {code, pack[31:2]};
                                if (out_idx[3:0] == 4'd15) begin
                    haz_we    <= 1'b1;
                    haz_waddr <= out_idx >> 4;
                    haz_wdata <= {code, pack[31:2]};
                end
                out_idx <= out_idx + 1;
                if (out_idx == W*H-1) begin
                    done <= 1'b1;  busy <= 1'b0;
                end
            end
        end
    end
endmodule