// NanoTecmo: Tecmo's Rygar, Silk Worm, Gemini Wing and Back Fire for the
// Sipeed Tang Nano 20K.
// Board layer from NanoTrojan / NanoDeco by Dan MacDonald (menu, loader,
// SDRAM, HDMI, SNES pads).
//
// Top level: clocks, SNES pads (SNESTang pinout), game selection menu,
// SPI-flash ROM loader, JTFRAME SDRAM controller on the embedded SDRAM (fixed
// SDRAM clock phase, sdram_cal.v) and line-doubled HDMI output with audio
// (UzeTang's hdmi_lite) and the same sound on the on-board I2S amplifier.
// SNES pads are read with UzeTang's scanner.
//
// The game is src/tecmo/tecmo_game.v, connected to the SDRAM by
// gen/tecmo_game_sdram.v. Its two Z80s are tv80 cores (src/t80s_tv80.v).

module nanotecmo(
    input         sys_clk,      // 27 MHz

    // HDMI
    output  [2:0] tmds_d_p, tmds_d_n,
    output        tmds_clk_p, tmds_clk_n,

    // SNES controllers, same pins as SNESTang/NESTang on the Nano 20K
    output        joy1_strb, joy1_clk,
    input         joy1_data,
    output        joy2_strb, joy2_clk,
    input         joy2_data,

    // On-board SPI flash (ROM images stored after the bitstream)
    output        flash_spi_cs_n,
    output        flash_spi_clk,
    output        flash_spi_mosi,
    input         flash_spi_miso,
    output        flash_spi_wp_n,
    output        flash_spi_hold_n,

    output  [5:0] led,          // active low, see the end of this file

    // On-board MAX98357A I2S amplifier
    output        hp_bck,
    output        hp_ws,
    output        hp_din,
    output        pa_en,

    // Embedded SDRAM
    output        O_sdram_clk,
    output        O_sdram_cke,
    output        O_sdram_cs_n,
    output        O_sdram_cas_n,
    output        O_sdram_ras_n,
    output        O_sdram_wen_n,
    inout  [31:0] IO_sdram_dq,
    output [10:0] O_sdram_addr,
    output  [1:0] O_sdram_ba,
    output  [3:0] O_sdram_dqm
`ifdef VERILATOR
   ,output [15:0] sim_sdram_din     // simulation only, see tang_sdram.v
`endif
);

// Flash image locations (see tools/mkflash.py): one game per 1 MB slot
// after the bitstream (under 1 MB): Rygar, Silk Worm, Gemini Wing, Back Fire

// ---------------------------------------------------------------------------
// Clocks and resets
wire clk, clk24, clk_sdram, clk_tmds, clk_pixel, locked;
wire [3:0] cal_setting;     // SDRAM clock phase, 22.5 degree steps

tang_pll u_pll(
    .clk27      ( sys_clk   ),
    .sdram_phase( cal_setting ),
    .clk48      ( clk       ),
    .clk48_sdram( clk_sdram ),
    .clk24      ( clk24     ),
    .clk_tmds   ( clk_tmds  ),
    .clk_pixel  ( clk_pixel ),
    .locked     ( locked    )
);

assign O_sdram_clk = clk_sdram;

// The reset only waits for the first PLL lock: changing the SDRAM clock phase
// at run time must not reset the system if LOCK blinks.
reg [7:0] por_cnt = 0;
reg       rst_sys = 1;
reg       locked_once = 0;
always @(posedge clk) begin
    if( locked ) locked_once <= 1;
    if( !locked && !locked_once ) begin
        por_cnt <= 0;
        rst_sys <= 1;
    end else begin
        if( !(&por_cnt) ) por_cnt <= por_cnt + 8'd1;
        rst_sys <= ~&por_cnt;
    end
end

reg [2:0] hrst_s;
always @(posedge clk_pixel) hrst_s <= { hrst_s[1:0], ~locked_once };

// Pixel clock enable for the game. The arcade runs at 6 MHz, 384x264
// pixels a frame: 59.19 Hz. To match the 60 Hz HDMI output exactly, the
// pixel clock is 48 MHz * 396/3125 = 6.0826 MHz instead, so one arcade frame
// takes 101376 * 3125/396 = 800000 clocks of 48 MHz = 16.667 ms, the same as
// the HDMI frame (800x525 at 25.2 MHz, which comes from the same 27 MHz
// crystal). Only the video timing (and so the game's speed, which follows
// the frames) is 1.4% faster; the CPUs and sound chips keep their own clocks.
reg  [11:0] pxl_acc = 0;
reg         pxl_cen = 0;
wire [12:0] pxl_nx  = { 1'b0, pxl_acc } + 13'd396;
always @(posedge clk) begin
    pxl_cen  <= pxl_nx >= 13'd3125;
    pxl_acc  <= pxl_nx >= 13'd3125 ? pxl_nx[11:0] - 12'd3125 : pxl_nx[11:0];
end

// ---------------------------------------------------------------------------
// SNES controllers (UzeTang's snes_pad_scan). Buttons, 1 = pressed:
// [11:0] = R L X A RT LT DN UP START SELECT Y B  (bits 15:12 unused)
wire [15:0] pad1_raw, pad2_raw;
wire [11:0] pad1 = pad1_raw[11:0], pad2 = pad2_raw[11:0];
wire        pad1_conn, pad2_conn;

snes_pad_scan #(.FREQ(48_000_000)) u_pad1(
    .clk        ( clk       ),
    .rst        ( rst_sys   ),
    .pad_latch  ( joy1_strb ),
    .pad_clk    ( joy1_clk  ),
    .pad_data   ( joy1_data ),
    .buttons    ( pad1_raw  ),
    .connected  ( pad1_conn )
);

snes_pad_scan #(.FREQ(48_000_000)) u_pad2(
    .clk        ( clk       ),
    .rst        ( rst_sys   ),
    .pad_latch  ( joy2_strb ),
    .pad_clk    ( joy2_clk  ),
    .pad_data   ( joy2_data ),
    .buttons    ( pad2_raw  ),
    .connected  ( pad2_conn )
);

// Game controls, active high:
//   D-pad -> joystick (up, down, left, right)
//   B or Y -> button 1 (Rygar: attack; the shooters: fire)
//   A      -> button 2 (Rygar: jump; Gemini Wing: gunball; Silk Worm, Back Fire: button 2)
//   X      -> button 3 (Silk Worm only)
//   START  -> 1P/2P start, SELECT -> coin (pad 1: coin A, pad 2: coin B)
wire [3:0] joy1 = { pad1[4], pad1[5], pad1[6], pad1[7] };
wire [3:0] joy2 = { pad2[4], pad2[5], pad2[6], pad2[7] };
wire [2:0] but1 = { pad1[9], pad1[8], pad1[0] | pad1[1] };
wire [2:0] but2 = { pad2[9], pad2[8], pad2[0] | pad2[1] };
wire [1:0] start_btn = { pad2[3], pad1[3] };


// ---------------------------------------------------------------------------
// Menu / loader state machine
localparam [2:0] ST_MENU = 3'd0, ST_LOAD = 3'd1, ST_WAIT = 3'd2, ST_RUN = 3'd3, ST_PROBE = 3'd4;
reg  [2:0] st;
reg  [3:0] avail;               // games found in flash (bit n = slot n)
reg  [1:0] psel;                // slot being checked at power up
reg        probing;
reg  [1:0] sel;                 // slot (game)
// SELECT inserts a coin: pad 1 in coin slot A, pad 2 in coin slot B
wire [1:0] coin      = { pad2[2], pad1[2] };
reg [11:0] pad_l;
reg  [8:0] hold_cnt;         // in pad scans (every 4 ms)
reg [11:0] wait_cnt;
reg        strb_l;
reg        ld_start;
reg        cal_sweep, cal_up, cal_dn, cal_started;
wire       cal_busy;
wire       ld_busy, ld_done, ld_error, ioctl_rom;
wire       sdram_init, dwnld_busy;
wire [11:0] pads  = pad1 | pad2;
wire [11:0] press = pads & ~pad_l;
wire [15:0] ld_dipsw;
wire  [7:0] ld_vol;
reg  [15:0] dipsw;
reg   [7:0] snd_vol;

always @(posedge clk) begin
    if( rst_sys ) begin
        st       <= ST_PROBE;
        sel      <= 0;
        avail    <= 0;
        psel     <= 0;
        probing  <= 0;
        pad_l    <= 0;
        hold_cnt <= 0;
        ld_start <= 0;
        cal_sweep   <= 0;
        cal_up      <= 0;
        cal_dn      <= 0;
        cal_started <= 0;
        dipsw    <= 16'hffff;
        snd_vol  <= 8'h80;
    end else begin
        pad_l    <= pads;
        ld_start <= 0;
        cal_sweep <= 0;
        cal_up    <= 0;
        cal_dn    <= 0;
        if( !cal_started ) begin            // SDRAM calibration at power up
            cal_sweep   <= 1;
            cal_started <= 1;
        end
        case( st )
            // at power up, read each slot's header: the menu only lists games
            // that mkflash.py wrote completely
            ST_PROBE: begin
                if( !probing ) begin
                    probing  <= 1;
                    ld_start <= 1;
                end else if( ld_done ) begin
                    probing <= 0;
                    avail[psel] <= ~ld_error;
                    if( psel == 2'd3 ) st <= ST_MENU;
                    psel <= psel + 2'd1;
                end
            end
            ST_MENU: begin
                // the selection starts on (and moves to) a game in flash
                if( !avail[sel] && avail != 4'd0 ) sel <= sel + 2'd1;
                // UP/DOWN move to the previous/next game that is in flash
                if( press[4] ) begin
                    if( sel >= 2'd1 && avail[sel-2'd1] ) sel <= sel - 2'd1;
                    else if( sel >= 2'd2 && avail[sel-2'd2] ) sel <= sel - 2'd2;
                    else if( sel == 2'd3 && avail[0] ) sel <= 2'd0;
                end
                if( press[5] ) begin
                    if( sel <= 2'd2 && avail[sel+2'd1] ) sel <= sel + 2'd1;
                    else if( sel <= 2'd1 && avail[sel+2'd2] ) sel <= sel + 2'd2;
                    else if( sel == 2'd0 && avail[3] ) sel <= 2'd3;
                end
                // LEFT/RIGHT or L/R: step through the SDRAM timing settings
                if( !cal_busy && cal_started && !cal_sweep ) begin
                    cal_up <= press[7] | press[11];
                    cal_dn <= (press[6] | press[10]) & ~(press[7] | press[11]);
                end
                if( (press[8] | press[3]) && avail[sel] && !sdram_init && !cal_busy && cal_started && !cal_sweep ) begin   // A or START
                    ld_start <= 1;
                    st       <= ST_LOAD;
                end
            end
            ST_LOAD: if( ld_done ) begin
                if( ld_error ) st <= ST_MENU;
                else begin
                    dipsw    <= ld_dipsw;
                    snd_vol  <= ld_vol;
                    wait_cnt <= 0;
                    st       <= ST_WAIT;
                end
            end
            ST_WAIT: begin  // let the last SDRAM writes finish
                if( dwnld_busy ) wait_cnt <= 0;
                else wait_cnt <= wait_cnt + 12'd1;
                if( &wait_cnt ) st <= ST_RUN;
            end
            ST_RUN: begin
                // SELECT+START held for 2 s on pad 1 returns to the menu
                // count pad scans (joy1_strb pulses every 4 ms): 500 = 2 s
                strb_l <= joy1_strb;
                if( !(pad1[2] & pad1[3]) ) hold_cnt <= 0;
                else if( joy1_strb & ~strb_l ) hold_cnt <= hold_cnt + 9'd1;
                if( hold_cnt == 9'd500 ) begin
                    hold_cnt <= 0;
                    st       <= ST_MENU;
                end
            end
        endcase
    end
end

wire game_rst = rst_sys | (st != ST_RUN);
wire [1:0] slot = st == ST_PROBE ? psel : sel;


// ---------------------------------------------------------------------------
// SPI flash loader
wire [25:0] ioctl_addr;
wire  [7:0] ioctl_dout;
wire        ioctl_wr;

assign flash_spi_wp_n   = 1;
assign flash_spi_hold_n = 1;

flash_loader u_loader(
    .rst        ( rst_sys       ),
    .clk        ( clk           ),
    .start      ( ld_start      ),
    .base       ( { 1'b0, {1'b0, slot} + 3'd1, 20'h00000 } ),   // 0x100000 + slot * 0x100000
    .probe      ( st == ST_PROBE ),
    .busy       ( ld_busy       ),
    .done       ( ld_done       ),
    .error      ( ld_error      ),
    .dipsw      ( ld_dipsw      ),
    .snd_vol    ( ld_vol        ),
    .ioctl_addr ( ioctl_addr    ),
    .ioctl_dout ( ioctl_dout    ),
    .ioctl_wr   ( ioctl_wr      ),
    .ioctl_rom  ( ioctl_rom     ),
    .flash_cs_n ( flash_spi_cs_n),
    .flash_clk  ( flash_spi_clk ),
    .flash_mosi ( flash_spi_mosi),
    .flash_miso ( flash_spi_miso)
);

// ---------------------------------------------------------------------------
// SDRAM timing calibration (owns the SDRAM programming port while busy)
wire [21:0] cal_addr;
wire [15:0] cal_data;
wire  [1:0] cal_ba;
wire        cal_we, cal_rd, cal_sdram_rst;
wire [15:0] cal_good;
wire        cal_sweeping;

// ---------------------------------------------------------------------------
// Game + JTFRAME memory glue
wire [21:0] ba0_addr, ba1_addr, ba2_addr, ba3_addr, prog_addr;
wire  [3:0] ba_rd, ba_wr, ba_dst, ba_dok, ba_rdy, ba_ack;
wire [15:0] ba0_din, ba1_din, ba2_din, ba3_din, prog_data, sdram_dout;
wire  [1:0] ba0_dsn, ba1_dsn, ba2_dsn, ba3_dsn, prog_ba, prog_mask;
wire        prog_we, prog_rd, prog_rdy, prog_ack, prog_dst, prog_dok;
wire  [3:0] red, green, blue;
wire        LHBL, LVBL, HS, VS, game_late;
wire signed [15:0] snd;
wire  [2:0] game;

tecmo_game_sdram u_game(
    .rst        ( game_rst      ),
    .clk        ( clk           ),
    .pxl_cen    ( pxl_cen       ),
    .dsw_a      ( dipsw[7:0]    ),
    .dsw_b      ( dipsw[15:8]   ),
    .joy1       ( joy1          ),
    .joy2       ( joy2          ),
    .but1       ( but1          ),
    .but2       ( but2          ),
    .start      ( start_btn     ),
    .coin       ( coin          ),
    .red        ( red           ),
    .green      ( green         ),
    .blue       ( blue          ),
    .LHBL       ( LHBL          ),
    .LVBL       ( LVBL          ),
    .HS         ( HS            ),
    .VS         ( VS            ),
    .snd        ( snd           ),
    .game       ( game          ),
    .late       ( game_late     ),

    .ioctl_addr ( ioctl_addr    ),
    .ioctl_dout ( ioctl_dout    ),
    .ioctl_wr   ( ioctl_wr      ),
    .ioctl_rom  ( ioctl_rom     ),
    .dwnld_busy ( dwnld_busy    ),

    .ba0_addr   ( ba0_addr      ),
    .ba1_addr   ( ba1_addr      ),
    .ba2_addr   ( ba2_addr      ),
    .ba3_addr   ( ba3_addr      ),
    .ba_rd      ( ba_rd         ),
    .ba_wr      ( ba_wr         ),
    .ba0_din    ( ba0_din       ),
    .ba1_din    ( ba1_din       ),
    .ba2_din    ( ba2_din       ),
    .ba3_din    ( ba3_din       ),
    .ba0_dsn    ( ba0_dsn       ),
    .ba1_dsn    ( ba1_dsn       ),
    .ba2_dsn    ( ba2_dsn       ),
    .ba3_dsn    ( ba3_dsn       ),
    .ba_ack     ( ba_ack        ),
    .ba_rdy     ( ba_rdy        ),
    .ba_dst     ( ba_dst        ),
    .ba_dok     ( ba_dok        ),
    .data_read  ( sdram_dout    ),

    .prog_addr  ( prog_addr     ),
    .prog_data  ( prog_data     ),
    .prog_mask  ( prog_mask     ),
    .prog_ba    ( prog_ba       ),
    .prog_we    ( prog_we       ),
    .prog_rd    ( prog_rd       ),
    .prog_ack   ( prog_ack      ),
    .prog_dst   ( prog_dst      ),
    .prog_dok   ( prog_dok      ),
    .prog_rdy   ( prog_rdy      )
);

sdram_cal u_cal(
    .rst        ( rst_sys       ),
    .clk        ( clk           ),
    .sweep      ( cal_sweep     ),
    .step_up    ( cal_up        ),
    .step_dn    ( cal_dn        ),
    .busy       ( cal_busy      ),
    .sweeping   ( cal_sweeping  ),
    .setting    ( cal_setting   ),
    .good       ( cal_good      ),
    .sdram_rst  ( cal_sdram_rst ),
    .sdram_init ( sdram_init    ),
    .prog_addr  ( cal_addr      ),
    .prog_data  ( cal_data      ),
    .prog_ba    ( cal_ba        ),
    .prog_we    ( cal_we        ),
    .prog_rd    ( cal_rd        ),
    .prog_ack   ( prog_ack      ),
    .prog_dst   ( prog_dst      ),
    .dout       ( sdram_dout    )
);

tang_sdram u_sdram(
    .rst        ( rst_sys | cal_sdram_rst ),
    .clk        ( clk           ),
    .init       ( sdram_init    ),
    .prog_en    ( cal_busy | ioctl_rom | dwnld_busy ),
    .dq_neg     ( 1'b1          ),   // read data on the falling edge
    .ba0_addr   ( ba0_addr      ),
    .ba1_addr   ( ba1_addr      ),
    .ba2_addr   ( ba2_addr      ),
    .ba3_addr   ( ba3_addr      ),
    .ba_rd      ( ba_rd         ),
    .ba_wr      ( ba_wr         ),
    .ba0_din    ( ba0_din       ),
    .ba1_din    ( ba1_din       ),
    .ba2_din    ( ba2_din       ),
    .ba3_din    ( ba3_din       ),
    .ba0_dsn    ( ba0_dsn       ),
    .ba1_dsn    ( ba1_dsn       ),
    .ba2_dsn    ( ba2_dsn       ),
    .ba3_dsn    ( ba3_dsn       ),
    .ba_ack     ( ba_ack        ),
    .ba_rdy     ( ba_rdy        ),
    .ba_dst     ( ba_dst        ),
    .ba_dok     ( ba_dok        ),
    .dout       ( sdram_dout    ),
    .prog_addr  ( cal_busy ? cal_addr : prog_addr ),
    .prog_data  ( cal_busy ? cal_data : prog_data ),
    .prog_dsn   ( cal_busy ? 2'b00    : prog_mask ),
    .prog_ba    ( cal_busy ? cal_ba   : prog_ba   ),
    .prog_we    ( cal_busy ? cal_we   : prog_we   ),
    .prog_rd    ( cal_busy ? cal_rd   : prog_rd   ),
    .prog_dok   ( prog_dok      ),
    .prog_rdy   ( prog_rdy      ),
    .prog_dst   ( prog_dst      ),
    .prog_ack   ( prog_ack      ),
    .IO_sdram_dq( IO_sdram_dq   ),
    .O_sdram_addr(O_sdram_addr  ),
    .O_sdram_ba ( O_sdram_ba    ),
    .O_sdram_dqm( O_sdram_dqm   ),
    .O_sdram_wen_n(O_sdram_wen_n),
    .O_sdram_cas_n(O_sdram_cas_n),
    .O_sdram_ras_n(O_sdram_ras_n),
    .O_sdram_cs_n( O_sdram_cs_n ),
    .O_sdram_cke( O_sdram_cke   )
`ifdef VERILATOR
   ,.sim_sdram_din( sim_sdram_din )
`endif
);

// ---------------------------------------------------------------------------
// Video and audio out
tang_video u_video(
    .clk        ( clk           ),
    .pxl_cen    ( pxl_cen       ),
    .red        ( red           ),
    .green      ( green         ),
    .blue       ( blue          ),
    .LHBL       ( LHBL          ),
    .LVBL       ( LVBL          ),
    .snd        ( snd           ),
    .menu_on    ( st != ST_RUN  ),
    .loading    ( st == ST_LOAD ),
    .sel        ( sel           ),
    .avail      ( avail         ),
    .progress   ( ioctl_addr[20:15] ),     // 0..31 over the 0xF8000-byte image
    .clk_pixel  ( clk_pixel     ),
    .clk_tmds   ( clk_tmds      ),
    .hdmi_rst   ( hrst_s[2]     ),
    .tmds_d_p   ( tmds_d_p      ),
    .tmds_d_n   ( tmds_d_n      ),
    .tmds_clk_p ( tmds_clk_p    ),
    .tmds_clk_n ( tmds_clk_n    )
);

tang_i2s u_i2s(
    .clk        ( clk           ),
    .snd        ( snd           ),
    .bck        ( hp_bck        ),
    .ws         ( hp_ws         ),
    .din        ( hp_din        ),
    .pa_en      ( pa_en         )
);

// LEDs (active low), for testing on the board:
//   0 = loading, 1 = game running,
//   2 = blinks with the game's frames (every 32 frames),
//   3 = the main Z80 read its program from the SDRAM in the last frame,
//   4 = the last game frame had a pixel that wasn't black,
//   5 = the SDRAM test passed at the phase in use
reg  [4:0] dbg_frames = 0;
reg        dbg_main = 0, dbg_main_frame = 0;
reg        dbg_lit = 0, dbg_lit_frame = 0, dbg_lvbl_l = 0;
always @(posedge clk) begin
    dbg_lvbl_l <= LVBL;
    if( LVBL & ~dbg_lvbl_l ) begin
        dbg_frames    <= dbg_frames + 5'd1;
        dbg_lit_frame <= dbg_lit;
        dbg_lit       <= 0;
        dbg_main_frame <= dbg_main;
        dbg_main       <= 0;
    end
    if( pxl_cen && LHBL && LVBL && (red != 0 || green != 0 || blue != 0) ) dbg_lit <= 1;
    if( ba_rd[0] && ba_ack[0] ) dbg_main <= 1;
end
assign led = ~{ cal_good[cal_setting] && !cal_busy, dbg_lit_frame && st == ST_RUN,
                dbg_main_frame && st == ST_RUN, dbg_frames[4] && st == ST_RUN,
                st == ST_RUN, ld_busy };

endmodule
