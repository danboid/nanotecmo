`timescale 1ns/1ps
// Behavioural model of the GW2AR-18 embedded SDRAM: 2M x 32, 4 banks,
// 2048 rows x 256 columns. Supports MODE, ACT, READ, WRITE, PRE, REF.
// CAS latency and burst length come from the mode register. Reads drive DQ
// tAC after the clock edge CL-1 cycles after the READ and hold it tOH after
// the following edge, as a real part does.
module vsdram_model #(
    parameter real TAC = 5.4,
    parameter real TOH = 2.5
)(
    input             clk,
    input             cke,
    input             cs_n, ras_n, cas_n, we_n,
    input      [10:0] addr,
    input       [1:0] ba,
    input       [3:0] dqm,
    inout      [31:0] dq,
    input      [15:0] sim_din     // write data (JTFRAME splits DQ in Verilator)
);

reg [31:0] mem [0:4*2048*256-1];
reg [10:0] open_row [0:3];
reg  [3:0] row_open;
reg  [2:0] cl;
reg  [3:0] bl;
reg        single_wr;

integer i;
initial begin
    for( i=0; i<4*2048*256; i=i+1 ) mem[i] = 32'hdeadbeef;
    row_open = 0;
    cl = 2; bl = 1; single_wr = 1;
end

// read pipeline
reg  [31:0] rd_data [0:7];
reg         rd_valid[0:7];
reg  [31:0] dq_out;
reg         dq_oe = 0;
assign dq = dq_oe ? dq_out : 32'hzzzzzzzz;

reg [1:0]  bur_ba;
reg [10:0] bur_row;
reg [7:0]  bur_col;
reg [3:0]  bur_left;
reg        bur_rd;

function [20:0] idx(input [1:0] b, input [10:0] r, input [7:0] c);
    idx = { b, r, c };
endfunction

integer k;
initial for( k=0; k<8; k=k+1 ) rd_valid[k] = 0;

always @(posedge clk) begin
    // shift the read pipeline
    for( k=0; k<7; k=k+1 ) begin
        rd_data[k]  <= rd_data[k+1];
        rd_valid[k] <= rd_valid[k+1];
    end
    rd_valid[7] <= 0;

    // continue a read burst
    if( bur_rd && bur_left!=0 ) begin
        rd_data [cl-1] <= mem[idx(bur_ba,bur_row,bur_col)];
        rd_valid[cl-1] <= 1;
        bur_col  <= { bur_col[7:2], bur_col[1:0]+2'd1 } ;
        bur_left <= bur_left - 1;
    end

    if( cke && !cs_n ) begin
        case( {ras_n, cas_n, we_n} )
            3'b000: begin // MODE
                cl        <= addr[6:4];
                bl        <= addr[2:0]==0 ? 1 : addr[2:0]==1 ? 2 : addr[2:0]==2 ? 4 : 8;
                single_wr <= addr[9];
            end
            3'b011: begin // ACT
                if( row_open[ba] ) $display("%t SDRAM: ACT on open bank %0d", $time, ba);
                open_row[ba] <= addr;
                row_open[ba] <= 1;
            end
            3'b101: begin // READ
`ifdef MODEL_DEBUG
                if( tb.game_rst==0 && tb.dbgcnt<60 && ba==0 ) $display("%t READ ba=%0d col=%h bl=%0d cl=%0d", $time, ba, addr[7:0], bl, cl);
`endif
                if( !row_open[ba] ) $display("%t SDRAM: READ on closed bank %0d", $time, ba);
                rd_data [cl-1] <= mem[idx(ba,open_row[ba],addr[7:0])];
                rd_valid[cl-1] <= 1;
                bur_rd   <= 1;
                bur_ba   <= ba;
                bur_row  <= open_row[ba];
                bur_col  <= { addr[7:2], addr[1:0]+2'd1 };
                bur_left <= bl-1;
                if( addr[10] ) row_open[ba] <= 0;   // auto precharge after burst
            end
            3'b100: begin // WRITE
                if( !row_open[ba] ) $display("%t SDRAM: WRITE on closed bank %0d", $time, ba);
                if( !dqm[0] ) mem[idx(ba,open_row[ba],addr[7:0])][ 7: 0] <= sim_din[ 7: 0];
                if( !dqm[1] ) mem[idx(ba,open_row[ba],addr[7:0])][15: 8] <= sim_din[15: 8];
                if( !dqm[2] ) mem[idx(ba,open_row[ba],addr[7:0])][23:16] <= dq[23:16];
                if( !dqm[3] ) mem[idx(ba,open_row[ba],addr[7:0])][31:24] <= dq[31:24];
                bur_rd <= 0;
                if( !single_wr ) $display("%t SDRAM: burst writes not modelled", $time);
                if( addr[10] ) row_open[ba] <= 0;
            end
            3'b010: begin // PRECHARGE
                if( addr[10] ) row_open <= 0; else row_open[ba] <= 0;
            end
            3'b001: begin // REFRESH
                if( row_open != 0 ) $display("%t SDRAM: REFRESH with open rows", $time);
            end
            default:;
        endcase
    end
end

// output timing: a READ at edge n with CL=2 puts its first word in rd_data[1].
// The part drives it tAC after edge n+1 so the controller can sample it at
// edge n+2 (CL=2); it stays valid until tOH after edge n+2.
// zero-delay output: the word is driven right after the SDRAM clock edge
// CL-1 cycles after the READ and replaced at the next edge. The controller
// samples half a cycle later (180-degree SDRAM clock), as with the timed model.
always @(posedge clk) begin
    dq_oe  <= #6 rd_valid[1];      // ~tAC + board delay
    dq_out <= #6 rd_data[1];
end

endmodule
