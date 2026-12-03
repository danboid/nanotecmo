// Fixed SDRAM timing (replaces the power-up calibration to save logic):
// SDRAM clock at phase 8 (180 degrees) and read data taken on the falling
// clock edge, i.e. on the SDRAM's own clock edge. This works for any total
// FPGA-to-SDRAM-and-back delay from 0 to about 15 ns (see sim/cal).
// src/sdram_cal_sweep.v is the full calibration, which no longer fits
// together with the sound.
module sdram_cal #(parameter WORDS_LOG2 = 10)(
    input rst, input clk, input sweep, input step_up, input step_dn,
    output busy, output sweeping, output [3:0] setting, output [15:0] good,
    output reg sdram_rst, input sdram_init,
    output [21:0] prog_addr, output [15:0] prog_data, output [1:0] prog_ba,
    output prog_we, output prog_rd, input prog_ack, input prog_dst, input [15:0] dout
);
assign busy = 0, sweeping = 0, setting = 4'd8, good = 16'hffff;
assign prog_addr = 0, prog_data = 0, prog_ba = 0, prog_we = 0, prog_rd = 0;
always @(posedge clk) sdram_rst <= rst;
endmodule
