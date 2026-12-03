// JTFRAME SDRAM controller on the GW2AR-18's embedded 64 Mbit SDRAM
//
// The embedded SDRAM is 2M x 32 (4 banks, 2048 rows, 256 columns). JTFRAME's
// controller expects a 16-bit device with 4 banks of 8192 rows x 512 columns.
// Only the low 16 data bits are used here (DQM[3:2] held high), giving 1 MB
// per bank: enough for Trojan, whose largest bank (3) holds 0x88000 bytes.
//
// Bank-relative 16-bit word address L[18:0] is mapped onto the controller's
// 22-bit address so that its column field is {0, L[7:0]} and its row field is
// L[18:8]:
//      C = { 2'b00, L[18:8], 1'b0, L[7:0] }
// JTFRAME drives A9 of the column with C[21] and A8 with C[8], both 0 here.

module tang_sdram(
    input             rst,
    input             clk,
    output            init,
    input             prog_en,
    input             dq_neg,     // sample read data on the falling edge (sdram_cal)

    input      [21:0] ba0_addr, ba1_addr, ba2_addr, ba3_addr,
    input       [3:0] ba_rd, ba_wr,
    input      [15:0] ba0_din, ba1_din, ba2_din, ba3_din,
    input       [1:0] ba0_dsn, ba1_dsn, ba2_dsn, ba3_dsn,
    output      [3:0] ba_ack, ba_rdy, ba_dst, ba_dok,
    output     [15:0] dout,

    input      [21:0] prog_addr,
    input      [15:0] prog_data,
    input       [1:0] prog_dsn,
    input       [1:0] prog_ba,
    input             prog_we,
    input             prog_rd,
    output            prog_dok, prog_rdy, prog_dst, prog_ack,

    // Embedded SDRAM pins (names as Gowin expects them for the GW2AR-18)
    inout      [31:0] IO_sdram_dq,
    output     [10:0] O_sdram_addr,
    output      [1:0] O_sdram_ba,
    output      [3:0] O_sdram_dqm,
    output            O_sdram_wen_n,
    output            O_sdram_cas_n,
    output            O_sdram_ras_n,
    output            O_sdram_cs_n,
    output            O_sdram_cke
`ifdef VERILATOR
   ,output     [15:0] sim_sdram_din  // for simulation: JTFRAME splits the DQ bus there
`endif
);

function [21:0] remap(input [21:0] l);
    remap = { 2'b00, l[18:8], 1'b0, l[7:0] };
endfunction

wire [12:0] sdram_a;
wire        dqml, dqmh;

assign O_sdram_addr = sdram_a[10:0];
assign O_sdram_dqm  = { 2'b11, dqmh, dqml };
assign IO_sdram_dq[31:16] = 16'hzzzz;

jtframe_board_sdram #(.SDRAMW(22), .MISTER(0)) u_sdram(
    .rst        ( rst                   ),
    .clk        ( clk                   ),
    .init       ( init                  ),
    .prog_en    ( prog_en               ),
    .dq_neg     ( dq_neg                ),

    .ba0_addr   ( remap(ba0_addr)       ),
    .ba1_addr   ( remap(ba1_addr)       ),
    .ba2_addr   ( remap(ba2_addr)       ),
    .ba3_addr   ( remap(ba3_addr)       ),
    .burst_addr ( 22'd0                 ),
    .burst_ba   ( 2'd0                  ),
    .burst_rd   ( 1'b0                  ),
    .burst_wr   ( 1'b0                  ),
    .ba_rd      ( ba_rd                 ),
    .ba_wr      ( ba_wr                 ),
    .ba0_din    ( ba0_din               ),
    .ba0_dsn    ( ba0_dsn               ),
    .ba1_din    ( ba1_din               ),
    .ba1_dsn    ( ba1_dsn               ),
    .ba2_din    ( ba2_din               ),
    .ba2_dsn    ( ba2_dsn               ),
    .ba3_din    ( ba3_din               ),
    .ba3_dsn    ( ba3_dsn               ),
    .burst_din  ( 16'd0                 ),
    .burst_ack  (                       ),
    .burst_rdy  (                       ),
    .burst_dst  (                       ),
    .burst_dok  (                       ),
    .ba_ack     ( ba_ack                ),
    .ba_rdy     ( ba_rdy                ),
    .ba_dst     ( ba_dst                ),
    .ba_dok     ( ba_dok                ),
    .dout       ( dout                  ),

    .prog_addr  ( remap(prog_addr)      ),
    .prog_data  ( prog_data             ),
    .prog_dsn   ( prog_dsn              ),
    .prog_ba    ( prog_ba               ),
    .prog_we    ( prog_we               ),
    .prog_rd    ( prog_rd               ),
    .prog_dok   ( prog_dok              ),
    .prog_rdy   ( prog_rdy              ),
    .prog_dst   ( prog_dst              ),
    .prog_ack   ( prog_ack              ),

    .sdram_dq   ( IO_sdram_dq[15:0]     ),
`ifdef VERILATOR
    .din        ( sim_sdram_din         ),
`endif
    .sdram_a    ( sdram_a               ),
    .sdram_dqml ( dqml                  ),
    .sdram_dqmh ( dqmh                  ),
    .sdram_nwe  ( O_sdram_wen_n         ),
    .sdram_ncas ( O_sdram_cas_n         ),
    .sdram_nras ( O_sdram_ras_n         ),
    .sdram_ncs  ( O_sdram_cs_n          ),
    .sdram_ba   ( O_sdram_ba            ),
    .sdram_cke  ( O_sdram_cke           )
);

endmodule
