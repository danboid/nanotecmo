// Clock generation for NanoDeco on the Tang Nano 20K (27 MHz crystal)
//
// PLL A : 27 MHz * 16/9 = 48 MHz  game/SDRAM clock (VCO 768 MHz)
//         CLKOUTP 48 MHz, phase set at run time (PSDA, 22.5 degree steps,
//                 chosen by sdram_cal) -> SDRAM clock pin
//         CLKOUTD 48/2 = 24 MHz -> JTFRAME clk24 (sound CPU, MCU, FM chips)
// PLL B : 27 MHz * 14/3 = 126 MHz TMDS bit clock /2 (OSER10 is DDR)
//         CLKDIV /5 -> 25.2 MHz HDMI pixel clock (640x480 at 60 Hz)
//
// Both PLLs use the same reference, so 25.2 MHz / 48 MHz = 21/40 exactly and
// the game's pixel clock enable (nanodeco.v) can be locked to the HDMI frame.

module tang_pll(
    input  clk27,
    input  [3:0] sdram_phase,   // CLKOUTP phase in 22.5 degree steps
    output clk48,
    output clk48_sdram,     // phase set by sdram_phase
    output clk24,
    output clk_tmds,        // 126 MHz
    output clk_pixel,       // 25.2 MHz
    output locked
);

wire lock_a, lock_b;
wire gnd = 1'b0;
assign locked = lock_a & lock_b;

rPLL #(
    .FCLKIN         ( "27"      ),
    .DYN_IDIV_SEL   ( "false"   ),
    .IDIV_SEL       ( 8         ),  // /9
    .DYN_FBDIV_SEL  ( "false"   ),
    .FBDIV_SEL      ( 15        ),  // *16
    .DYN_ODIV_SEL   ( "false"   ),
    .ODIV_SEL       ( 16        ),  // VCO = 768 MHz
    .PSDA_SEL       ( "1000"    ),  // not used: DYN_DA_EN
    .DYN_DA_EN      ( "true"    ),  // phase and duty from the PSDA/DUTYDA pins
    .DUTYDA_SEL     ( "1000"    ),
    .CLKOUT_FT_DIR  ( 1'b1      ),
    .CLKOUTP_FT_DIR ( 1'b1      ),
    .CLKOUT_DLY_STEP( 0         ),
    .CLKOUTP_DLY_STEP(0         ),
    .CLKFB_SEL      ( "internal"),
    .CLKOUT_BYPASS  ( "false"   ),
    .CLKOUTP_BYPASS ( "false"   ),
    .CLKOUTD_BYPASS ( "false"   ),
    .DYN_SDIV_SEL   ( 2         ),  // CLKOUTD = 24 MHz
    .CLKOUTD_SRC    ( "CLKOUT"  ),
    .CLKOUTD3_SRC   ( "CLKOUT"  ),
    .DEVICE         ( "GW2AR-18C")
) u_pll_game (
    .CLKOUT  ( clk48        ),
    .LOCK    ( lock_a       ),
    .CLKOUTP ( clk48_sdram  ),
    .CLKOUTD ( clk24        ),
    .CLKOUTD3(              ),
    .RESET   ( gnd          ),
    .RESET_P ( gnd          ),
    .CLKIN   ( clk27        ),
    .CLKFB   ( gnd          ),
    .FBDSEL  ( 6'd0         ),
    .IDSEL   ( 6'd0         ),
    .ODSEL   ( 6'd0         ),
    .PSDA    ( sdram_phase  ),
    .DUTYDA  ( sdram_phase + 4'd8 ),   // falling edge half a period later: 50% duty
    .FDLY    ( 4'd0         )
);

rPLL #(
    .FCLKIN         ( "27"      ),
    .DYN_IDIV_SEL   ( "false"   ),
    .IDIV_SEL       ( 2         ),  // /3
    .DYN_FBDIV_SEL  ( "false"   ),
    .FBDIV_SEL      ( 13        ),  // *14
    .DYN_ODIV_SEL   ( "false"   ),
    .ODIV_SEL       ( 8         ),  // VCO = 1008 MHz
    .PSDA_SEL       ( "0000"    ),
    .DYN_DA_EN      ( "false"   ),
    .DUTYDA_SEL     ( "1000"    ),
    .CLKOUT_FT_DIR  ( 1'b1      ),
    .CLKOUTP_FT_DIR ( 1'b1      ),
    .CLKOUT_DLY_STEP( 0         ),
    .CLKOUTP_DLY_STEP(0         ),
    .CLKFB_SEL      ( "internal"),
    .CLKOUT_BYPASS  ( "false"   ),
    .CLKOUTP_BYPASS ( "false"   ),
    .CLKOUTD_BYPASS ( "false"   ),
    .DYN_SDIV_SEL   ( 2         ),
    .CLKOUTD_SRC    ( "CLKOUT"  ),
    .CLKOUTD3_SRC   ( "CLKOUT"  ),
    .DEVICE         ( "GW2AR-18C")
) u_pll_hdmi (
    .CLKOUT  ( clk_tmds     ),
    .LOCK    ( lock_b       ),
    .CLKOUTP (              ),
    .CLKOUTD (              ),
    .CLKOUTD3(              ),
    .RESET   ( gnd          ),
    .RESET_P ( gnd          ),
    .CLKIN   ( clk27        ),
    .CLKFB   ( gnd          ),
    .FBDSEL  ( 6'd0         ),
    .IDSEL   ( 6'd0         ),
    .ODSEL   ( 6'd0         ),
    .PSDA    ( 4'd0         ),
    .DUTYDA  ( 4'd0         ),
    .FDLY    ( 4'd0         )
);

CLKDIV #(.DIV_MODE("5"), .GSREN("false")) u_div5(
    .CLKOUT ( clk_pixel ),
    .HCLKIN ( clk_tmds  ),
    .RESETN ( lock_b    ),
    .CALIB  ( 1'b0      )
);

endmodule
