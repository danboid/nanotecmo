`timescale 1ns/1ps
// Simulation-only replacement for tang_pll.v. As on the board, the 48 MHz
// game clock and the 25.2 MHz HDMI pixel clock are in the exact ratio 40:21
// (here both are multiples of a 0.496 ns step, so the ratio stays exact).
module tang_pll(
    input  clk27,
    input  [3:0] sdram_phase,   // ignored in simulation (always 180 degrees)
    output reg clk48 = 0,
    output clk48_sdram,
    output reg clk24 = 0,
    output clk_tmds,
    output reg clk_pixel = 0,
    output reg locked = 0
);
always #10.416 clk48 = ~clk48;          // 21 steps
always #19.840 clk_pixel = ~clk_pixel;  // 40 steps
always @(posedge clk48) clk24 <= ~clk24;
assign clk48_sdram = ~clk48;
assign clk_tmds    = 1'b0;
initial #1000 locked = 1;
endmodule
