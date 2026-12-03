// NanoTecmo: Tecmo's 1986-88 two-Z80 hardware (MAME tecmo.cpp)
//   Rygar (1986), Silk Worm (1988), Gemini Wing (1987), Back Fire (1988)
//
// game:  0 Rygar, 1 Silk Worm, 2 Gemini Wing, 3 Back Fire (bootleg: no
//        ADPCM), 4 Back Fire (Tecmo original, with ADPCM)
//
// Main CPU memory maps (MAME):
//              Rygar      Silkworm   Gemini/Back Fire
//   ROM        0000-bfff  0000-bfff  0000-bfff
//   work RAM   c000-cfff  d000-dfff  c000-cfff
//   text       d000-d7ff  c800-cfff  d000-d7ff
//   fg         d800-dbff  c400-c7ff  d800-dbff
//   bg         dc00-dfff  c000-c3ff  dc00-dfff
//   sprites    e000-e7ff  e000-e7ff  e800-efff
//   palette    e800-efff  e800-efff  e000-e7ff
//   bank       f000-f7ff: 2 kB window, bank register f808 (data >> 3)
//   I/O        f800-f80f (see below)
//
// Inputs are given in a common form and placed as each game reads them.

module tecmo_game(
    input             rst,
    input             clk,          // 48 MHz
    input             pxl_cen,      // ~6 MHz
    input       [2:0] game,

    input       [7:0] dsw_a,        // active high, as MAME's DSWA/DSWB
    input       [7:0] dsw_b,
    // controls, active high
    input       [3:0] joy1,         // up, down, left, right
    input       [3:0] joy2,
    input       [2:0] but1,         // buttons 3, 2, 1
    input       [2:0] but2,
    input       [1:0] start,        // 2P, 1P
    input       [1:0] coin,         // coin B, coin A

    output      [3:0] red, green, blue,
    output            LHBL, LVBL, HS, VS,
    output signed [15:0] snd,

    // ROMs (SDRAM)
    output     [16:0] main_addr,    // 0-bfff program, 10000-1ffff banks
    output            main_cs,
    input             main_ok,
    input       [7:0] main_data,

    output     [14:0] snd_addr,
    output            snd_cs,
    input             snd_ok,
    input       [7:0] snd_data,

    output     [14:0] pcm_addr,
    output            pcm_cs,
    input             pcm_ok,
    input       [7:0] pcm_data,

    output     [12:0] char_addr,    // 32-bit words
    output            char_cs,
    input             char_ok,
    input      [31:0] char_data,
    output     [15:0] fg_addr,
    output            fg_cs,
    input             fg_ok,
    input      [31:0] fg_data,
    output     [15:0] bg_addr,
    output            bg_cs,
    input             bg_ok,
    input      [31:0] bg_data,
    output     [15:0] obj_addr,
    output            obj_cs,
    input             obj_ok,
    input      [31:0] obj_data,

    output            late          // debug: a video line engine overran
);

wire is_rygar  = game == 3'd0;
wire is_silk   = game == 3'd1;
wire is_gemini = game == 3'd2;
wire is_bfire  = game == 3'd3 || game == 3'd4;
wire [1:0] vtype = is_rygar ? 2'd0 : is_silk ? 2'd1 : 2'd2;

// ---------------------------------------------------------------------------
// Clock enables
// main CPU: Rygar 6 MHz (48/8), the others 8 MHz (48/6)
// sound CPU and YM: 4 MHz (48/12); MSM5205: Rygar 400 kHz (48/120),
// the others 384 kHz (48/125)
wire main_cen, snd_cen;
wire main_busy = main_cs & ~main_ok;
wire snd_busy  = snd_cs  & ~snd_ok;

tecmo_cen #(.W(4)) u_main_cen( .clk(clk), .rst(rst), .div(is_rygar ? 4'd8 : 4'd6), .busy(main_busy), .cen(main_cen) );
tecmo_cen #(.W(4)) u_snd_cen ( .clk(clk), .rst(rst), .div(4'd12), .busy(snd_busy), .cen(snd_cen) );

reg [3:0] opl_cnt = 0;
reg [6:0] adpcm_cnt = 0;
reg       opl_cen = 0, adpcm_cen = 0;
always @(posedge clk) begin
    opl_cnt  <= opl_cnt == 4'd11 ? 4'd0 : opl_cnt + 4'd1;
    opl_cen  <= opl_cnt == 4'd0;
    adpcm_cnt <= adpcm_cnt == (is_rygar ? 7'd119 : 7'd124) ? 7'd0 : adpcm_cnt + 7'd1;
    adpcm_cen <= adpcm_cnt == 7'd0;
end

// ---------------------------------------------------------------------------
// Main CPU
wire [15:0] A;
wire  [7:0] cpu_dout;
reg   [7:0] cpu_din;
wire        mreq_n, iorq_n, rd_n, wr_n, rfsh_n, m1_n;
reg         int_n = 1;
wire        mem = !mreq_n && rfsh_n;
wire        rd  = mem && !rd_n;
wire        wr  = mem && !wr_n;

reg  ram_cs, txv_cs, fgv_cs, bgv_cs, sprv_cs, palv_cs, io_cs, rom_cs, bank_win;
always @(*) begin
    rom_cs   = mem && A < 16'hc000;
    bank_win = A[15:11] == 5'b11110;            // f000-f7ff
    io_cs    = A[15:4]  == 12'hf80;
    ram_cs = 0; txv_cs = 0; fgv_cs = 0; bgv_cs = 0; sprv_cs = 0; palv_cs = 0;
    if( is_silk ) begin
        bgv_cs  = A[15:10] == 6'b1100_00;        // c000-c3ff
        fgv_cs  = A[15:10] == 6'b1100_01;        // c400-c7ff
        txv_cs  = A[15:11] == 5'b1100_1;         // c800-cfff
        ram_cs = A[15:12] == 4'hd;              // d000-dfff
        sprv_cs = A[15:11] == 5'b1110_0;         // e000-e7ff
        palv_cs = A[15:11] == 5'b1110_1;         // e800-efff
    end else begin
        ram_cs = A[15:12] == 4'hc;              // c000-cfff
        txv_cs  = A[15:11] == 5'b1101_0;         // d000-d7ff
        fgv_cs  = A[15:10] == 6'b1101_10;        // d800-dbff
        bgv_cs  = A[15:10] == 6'b1101_11;        // dc00-dfff
        if( is_rygar ) begin
            sprv_cs = A[15:11] == 5'b1110_0;     // e000-e7ff
            palv_cs = A[15:11] == 5'b1110_1;     // e800-efff
        end else begin
            palv_cs = A[15:11] == 5'b1110_0;
            sprv_cs = A[15:11] == 5'b1110_1;
        end
    end
end

reg  [4:0] bank;
assign main_cs   = mem && (rom_cs || bank_win);
assign main_addr = bank_win ? { 1'b1, bank, A[10:0] } : { 1'b0, A };

// work RAM (4 kB)
wire [7:0] ram_q;
tecmo_spram #(.AW(12)) u_ram( .clk(clk), .addr(A[11:0]), .din(cpu_dout), .we(wr & ram_cs), .dout(ram_q) );

// video registers
reg  [7:0] fg_scr[0:2], bg_scr[0:2];
reg        flip;
reg        snd_latch_wr;
reg        wr_l;
always @(posedge clk) wr_l <= wr;

always @(posedge clk) begin
    snd_latch_wr <= 0;
    if( rst ) begin
        bank <= 0;
        flip <= 0;
        fg_scr[0] <= 0; fg_scr[1] <= 0; fg_scr[2] <= 0;
        bg_scr[0] <= 0; bg_scr[1] <= 0; bg_scr[2] <= 0;
    end else if( wr && !wr_l && io_cs ) begin
        case( A[3:0] )
            4'h0, 4'h1, 4'h2: fg_scr[A[1:0]] <= cpu_dout;
            4'h3: bg_scr[0] <= cpu_dout;
            4'h4: bg_scr[1] <= cpu_dout;
            4'h5: bg_scr[2] <= cpu_dout;
            4'h6: snd_latch_wr <= 1;
            4'h7: flip <= cpu_dout[0];
            4'h8: bank <= cpu_dout[7:3];
            default:;
        endcase
    end
end

// inputs (MAME tecmo.cpp INPUT_PORTS), 4 bits each, active high
// JOY1: left, right, down, up. JOY2: Rygar and Back Fire swap left/right.
wire [3:0] j1 = { joy1[3], joy1[2], joy1[0], joy1[1] };
wire [3:0] j2 = (is_rygar | is_bfire) ? { joy2[3], joy2[2], joy2[1], joy2[0] }
                                      : { joy2[3], joy2[2], joy2[0], joy2[1] };
// buttons: Rygar b0 = button 1, b1 = button 2;
// the others b0 = button 2, b1 = button 1 (b2 = button 3 on Silkworm)
wire [3:0] bt1 = is_rygar ? { 2'b00, but1[1], but1[0] } : { 1'b0, is_silk & but1[2], but1[0], but1[1] };
wire [3:0] bt2 = is_rygar ? { 2'b00, but2[1], but2[0] } : { 1'b0, is_silk & but2[2], but2[0], but2[1] };
// coins and starts
//   Rygar     f804: start2, start1, coin2, coin1 (bits 0-3)
//   Gemini    f805: start1, start2, coin1, coin2
//   Back Fire f805: start2, start1, coin1, coin2
//   Silkworm  f80f: start1, start2, coin1, coin2
wire [3:0] sys_ryg = { coin[0], coin[1], start[0], start[1] };
wire [3:0] sys_gem = { coin[1], coin[0], start[1], start[0] };
wire [3:0] sys_bf  = { coin[1], coin[0], start[0], start[1] };

reg [3:0] io_q;
always @(*) begin
    case( A[3:0] )
        4'h0: io_q = j1;
        4'h1: io_q = bt1;
        4'h2: io_q = j2;
        4'h3: io_q = bt2;
        4'h4: io_q = is_rygar ? sys_ryg : 4'd0;
        4'h5: io_q = is_gemini ? sys_gem : is_bfire ? sys_bf : 4'd0;
        4'h6: io_q = dsw_a[3:0];
        4'h7: io_q = dsw_a[7:4];
        4'h8: io_q = dsw_b[3:0];
        4'h9: io_q = dsw_b[7:4];
        4'hf: io_q = is_silk ? sys_gem : 4'd0;
        default: io_q = 4'd0;
    endcase
end

wire [7:0] vram_q;
always @(*) begin
    cpu_din = 8'hff;
    if( main_cs ) cpu_din = main_data;
    if( ram_cs  ) cpu_din = ram_q;
    if( txv_cs | fgv_cs | bgv_cs | sprv_cs | palv_cs ) cpu_din = vram_q;
    if( io_cs   ) cpu_din = { 4'd0, io_q };
end

// vertical blank interrupt, held until acknowledged (MAME irq0_line_hold)
reg lvbl_l;
always @(posedge clk) begin
    if( rst ) begin
        int_n  <= 1;
        lvbl_l <= 0;
    end else begin
        lvbl_l <= LVBL;
        if( !LVBL && lvbl_l ) int_n <= 0;
        if( !m1_n && !iorq_n ) int_n <= 1;
    end
end

T80s #(.Mode(0), .T2Write(1), .IOWait(1)) u_cpu(
    .RESET_n    ( ~rst      ),
    .CLK        ( clk       ),
    .CEN        ( main_cen  ),
    .WAIT_n     ( 1'b1      ),
    .INT_n      ( int_n     ),
    .NMI_n      ( 1'b1      ),
    .BUSRQ_n    ( 1'b1      ),
    .M1_n       ( m1_n      ),
    .MREQ_n     ( mreq_n    ),
    .IORQ_n     ( iorq_n    ),
    .RD_n       ( rd_n      ),
    .WR_n       ( wr_n      ),
    .RFSH_n     ( rfsh_n    ),
    .HALT_n     (           ),
    .BUSAK_n    (           ),
    .OUT0       ( 1'b0      ),
    .A          ( A         ),
    .DI         ( cpu_din   ),
    .DOUT       ( cpu_dout  )
);

// ---------------------------------------------------------------------------
tecmo_video u_video(
    .rst        ( rst       ),
    .clk        ( clk       ),
    .pxl_cen    ( pxl_cen   ),
    .vtype      ( vtype     ),
    .flip       ( flip      ),
    .cpu_addr   ( A[10:0]   ),
    .cpu_dout   ( cpu_dout  ),
    .cpu_we     ( wr        ),
    .txram_cs   ( txv_cs     ),
    .fgram_cs   ( fgv_cs     ),
    .bgram_cs   ( bgv_cs     ),
    .objram_cs  ( sprv_cs    ),
    .palram_cs  ( palv_cs    ),
    .dout       ( vram_q    ),
    .fg_sx      ( { fg_scr[1][0], fg_scr[0] } ),
    .fg_sy      ( fg_scr[2] ),
    .bg_sx      ( { bg_scr[1][0], bg_scr[0] } ),
    .bg_sy      ( bg_scr[2] ),
    .char_addr  ( char_addr ),
    .char_cs    ( char_cs   ),
    .char_ok    ( char_ok   ),
    .char_data  ( char_data ),
    .fg_addr    ( fg_addr   ),
    .fg_cs      ( fg_cs     ),
    .fg_ok      ( fg_ok     ),
    .fg_data    ( fg_data   ),
    .bg_addr    ( bg_addr   ),
    .bg_cs      ( bg_cs     ),
    .bg_ok      ( bg_ok     ),
    .bg_data    ( bg_data   ),
    .obj_addr   ( obj_addr  ),
    .obj_cs     ( obj_cs    ),
    .obj_ok     ( obj_ok    ),
    .obj_data   ( obj_data  ),
    .red        ( red       ),
    .green      ( green     ),
    .blue       ( blue      ),
    .LHBL       ( LHBL      ),
    .LVBL       ( LVBL      ),
    .HS         ( HS        ),
    .VS         ( VS        ),
    .vdump      (           ),
    .late       ( late      )
);

tecmo_sound u_sound(
    .rst        ( rst       ),
    .clk        ( clk       ),
    .cen4       ( snd_cen   ),
    .opl_cen    ( opl_cen   ),
    .adpcm_cen  ( adpcm_cen ),
    .rygar      ( is_rygar  ),
    .no_adpcm   ( game == 3'd3 ),
    .latch_wr   ( snd_latch_wr ),
    .latch_din  ( cpu_dout  ),
    .rom_addr   ( snd_addr  ),
    .rom_cs     ( snd_cs    ),
    .rom_ok     ( snd_ok    ),
    .rom_data   ( snd_data  ),
    .pcm_addr   ( pcm_addr  ),
    .pcm_cs     ( pcm_cs    ),
    .pcm_ok     ( pcm_ok    ),
    .pcm_data   ( pcm_data  ),
    .snd        ( snd       )
);

endmodule
