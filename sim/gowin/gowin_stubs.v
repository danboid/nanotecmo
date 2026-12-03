`timescale 1ns/1fs
// Behavioural stand-ins for Gowin primitives (simulation only)
module rPLL #(parameter FCLKIN="27", DYN_IDIV_SEL="false", IDIV_SEL=0, DYN_FBDIV_SEL="false", FBDIV_SEL=0,
  DYN_ODIV_SEL="false", ODIV_SEL=8, PSDA_SEL="0000", DYN_DA_EN="false", DUTYDA_SEL="1000",
  CLKOUT_FT_DIR=1'b1, CLKOUTP_FT_DIR=1'b1, CLKOUT_DLY_STEP=0, CLKOUTP_DLY_STEP=0, CLKFB_SEL="internal",
  CLKOUT_BYPASS="false", CLKOUTP_BYPASS="false", CLKOUTD_BYPASS="false", DYN_SDIV_SEL=2,
  CLKOUTD_SRC="CLKOUT", CLKOUTD3_SRC="CLKOUT", DEVICE="GW2AR-18C")(
  output reg CLKOUT=0, output reg LOCK=0, output CLKOUTP, output reg CLKOUTD=0, output CLKOUTD3,
  input RESET, RESET_P, CLKIN, CLKFB, input [5:0] FBDSEL, IDSEL, ODSEL, input [3:0] PSDA, DUTYDA, FDLY);
  // 27 MHz * (FBDIV+1)/(IDIV+1)
  real half = 1000.0/(27.0*(FBDIV_SEL+1)/(IDIV_SEL+1))/2.0;
  always #(half) CLKOUT = ~CLKOUT;
  assign CLKOUTP = PSDA_SEL=="1000" ? ~CLKOUT : CLKOUT;
  always @(posedge CLKOUT) CLKOUTD <= ~CLKOUTD;
  assign CLKOUTD3 = 0;
  initial #500 LOCK = 1;
endmodule

module CLKDIV #(parameter DIV_MODE="2", GSREN="false")(output reg CLKOUT=0, input HCLKIN, RESETN, CALIB);
  integer n=0;
  always @(posedge HCLKIN) begin
    n <= n==4 ? 0 : n+1;
    if( n==0 ) CLKOUT <= 1;
    if( n==2 ) CLKOUT <= 0;   // not 50% duty, fine for simulation
  end
endmodule

module ELVDS_OBUF(input I, output O, output OB);
  assign O = I; assign OB = ~I;
endmodule

module OSER10(output Q, input D0,D1,D2,D3,D4,D5,D6,D7,D8,D9, input PCLK, FCLK, RESET);
  assign Q = D0;
endmodule
