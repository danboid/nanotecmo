// HDMI output for NanoTecmo on the Tang Nano 20K (from NanoTrojan/NanoDeco)
//
// * Standard 640x480 at 60 Hz (800x525 total, 25.2 MHz, CEA-861 VIC 1), which
//   every HDMI display must accept.
// * The game's pixel clock enable is set by the top level so that the arcade
//   frame (384x264 pixels) lasts exactly as long as the HDMI frame: 60 Hz
//   instead of the original 59.19 Hz, so the game runs 1.4% faster. No frame
//   buffer is needed, only a 16-line buffer: the arcade lines (256 pixels)
//   come a little faster than the HDMI reads them (one arcade line every
//   1.99 HDMI lines, read over two HDMI lines); over the 224 lines the
//   writer gets about 1.3 lines further ahead, plus the start margin.
// * Scaling: 2.5x horizontally (pixels 3,2,3,2... wide: 256 -> 640) and 2x
//   vertically (224 -> 448, with 16 black lines above and below), so the
//   picture has the arcade monitor's proportions.
// * Alignment: at the start of the game's active frame (LVBL rising) the HDMI
//   counters must be five output lines before the first picture line (16).
//   If they are not, the HDMI timing generator is reset once to that
//   position; after that both run at exactly the same rate.
// * Text overlay for the game selection menu (40x30 cells of 16x16 pixels,
//   8x8 font doubled).
// * Audio: 48 kHz samples into HDMI data islands (UzeTang's hdmi_lite), and
//   to the on-board I2S amplifier from the top level.

module tang_video(
    // game clock domain
    input             clk,
    input             pxl_cen,
    input       [3:0] red, green, blue,
    input             LHBL, LVBL,
    input signed [15:0] snd,

    // menu state, game clock domain (re-synchronised here)
    input             menu_on,
    input             loading,
    input       [1:0] sel,          // flash slot (game)
    input       [3:0] avail,        // games found in flash
    input       [5:0] progress,     // 0..39 progress bar while loading

    // HDMI clocks
    input             clk_pixel,
    input             clk_tmds,
    input             hdmi_rst,

    output      [2:0] tmds_d_p, tmds_d_n,
    output            tmds_clk_p, tmds_clk_n
);

// ---------------------------------------------------------------------------
// Game side: write the current line into the line buffer
reg  [7:0] wr_x      = 0;
reg  [3:0] wr_line   = 0;   // arcade line number, mod 16
reg        lhbl_l    = 0, lvbl_l = 0;
reg        frame_tog = 0;   // toggles at the start of each active frame
wire       wr_en = pxl_cen & LHBL & LVBL;

always @(posedge clk) begin
    if( pxl_cen ) begin
        lhbl_l <= LHBL;
        lvbl_l <= LVBL;
        if( LHBL ) wr_x <= wr_x + 8'd1;
        if( LHBL & ~lhbl_l ) wr_x <= 8'd1;             // first pixel written with x=0 below
        if( ~LHBL & lhbl_l & LVBL ) wr_line <= wr_line + 4'd1;
        if( LVBL & ~lvbl_l ) begin
            wr_line   <= 0;
            frame_tog <= ~frame_tog;
        end
    end
end

wire [7:0] wr_xe = (LHBL & ~lhbl_l) ? 8'd0 : wr_x;

reg  [11:0] linebuf[0:4095];    // 16 lines of 256 pixels, 4:4:4 RGB
reg  [11:0] lb_q;
reg  [11:0] lb_ra;

always @(posedge clk) if( wr_en ) linebuf[{wr_line, wr_xe}] <= { red, green, blue };
always @(posedge clk_pixel) lb_q <= linebuf[lb_ra];

// ---------------------------------------------------------------------------
// HDMI side
wire [9:0] cx, cy;

// synchronisers
reg [2:0] ftog_s = 0;
reg [1:0] menu_s, load_s;
reg [3:0] sel_s;            // two 2-bit stages
reg [5:0] prog_s0, prog_s;
always @(posedge clk_pixel) begin
    ftog_s  <= { ftog_s[1:0], frame_tog };
    menu_s  <= { menu_s[0], menu_on };
    load_s  <= { load_s[0], loading };
    sel_s   <= { sel_s[1:0], sel    };
    prog_s0 <= progress;
    prog_s  <= prog_s0;
end

// At LVBL rising, the first arcade line is about to be drawn. It is complete
// about 2 HDMI lines later; the HDMI picture starts 5 lines later (line 16),
// which leaves a margin of ~1.5 arcade lines, and the writer stays less than
// 16 lines ahead of the reader through the frame.
localparam [9:0] SYNC_X = 10'd4,      // ~synchroniser latency in pixels
                 SYNC_Y = 10'd11;     // five output lines before picture line 16

reg align_rst = 0;
always @(posedge clk_pixel) begin
    align_rst <= 0;
    if( ftog_s[2] != ftog_s[1] ) begin
        // cx must be within SYNC_X +/- 2, i.e. 2..6 (bit tests, no adders)
        if( cy != SYNC_Y || cx[9:3] != 0 || cx[2:0] == 3'd0 || cx[2:0] == 3'd1 || cx[2:0] == 3'd7 )
            align_rst <= 1;
    end
end

// Pipeline: hdmi_lite registers rgb one clock after it decodes cx, so it
// expects the colour of pixel cx-1. Stage 0 works on pixel cx+1 and the
// result comes out two clocks later, i.e. for pixel cx-1 at that time.
// At cx = 799, stage 0 works on pixel 0 of the next line.
wire       wrap = cx == 10'd799;
wire [9:0] xa = wrap ? 10'd0 : cx + 10'd1;
wire [9:0] ya = cy + { 9'd0, wrap };
// xa < 640 and 16 <= ya < 464
wire [9:0] yg = ya - 10'd16;           // picture line (x2)
wire       in_game = !(xa[9] & (xa[8] | xa[7])) && !yg[9] && yg < 10'd448;

// 2.5x horizontal scaling: arcade pixel src for output pixel xa, with ph
// counting 0..4 over each 5 output pixels (2 arcade pixels)
reg  [7:0] src = 0;
reg  [2:0] ph  = 0;
always @(posedge clk_pixel) begin
    if( cx == 10'd798 ) begin
        src <= 8'd0;
        ph  <= 3'd0;
    end else begin
        ph  <= ph == 3'd4 ? 3'd0 : ph + 3'd1;
        if( ph == 3'd2 || ph == 3'd4 ) src <= src + 8'd1;
    end
end

// text
wire [5:0] tcol = xa[9:4];
wire [4:0] trow = ya[8:4];
reg  [7:0] txtrom[0:2047];
reg  [7:0] chr;
reg  [6:0] chr_d;
reg        s1_game, s2_game, s1_bar, s2_bar, s1_hi, s2_hi, chr_hi;
reg  [2:0] s1_fx, s2_fx, s1_fy;
reg  [7:0] font_q;

initial $readmemh("menu_text.hex", txtrom);

// NanoTrojan: the menu text is a ROM read through a register, so that it
// goes in block RAM. (NanoDeco wrote the SDRAM timing map into it, a write
// port that was tied off, and read it through the multiplexer below before
// the register: Yosys then built it from 256 LUT RAMs plus ~1000 LUTs of
// read multiplexers.) It is read one pixel ahead (pixel cx+2, the next
// stage-0 pixel), so txt_q holds the character of the stage-0 pixel.
wire       wrapb = cx >= 10'd798;
wire [9:0] xb    = cx == 10'd798 ? 10'd0 : cx == 10'd799 ? 10'd1 : cx + 10'd2;
wire [9:0] yb    = cy + { 9'd0, wrapb };
wire [4:0] trow_b = yb[8:4];
wire       loadrow_b = trow_b == 5'd20 || trow_b == 5'd22;
wire [10:0] taddr_b = { (loadrow_b && !load_s[1]) ? 5'd0 : trow_b, xb[9:4] };
reg  [7:0] txt_q;
always @(posedge clk_pixel) txt_q <= txtrom[taddr_b];

// rows used by the menu (see menu_text.hex):
//   rows 10, 12, 14, 16: games in slots 0-3   row 20: loading message
//   row 22: progress bar
wire       row_sel = trow == 5'd10 + { 2'd0, sel_s[3:2], 1'b0 };
reg  [3:0] av_s0, av_s;
always @(posedge clk_pixel) begin av_s0 <= avail; av_s <= av_s0; end
// rows of games that aren't in flash are blanked; row 18 says so if none is
wire       hide    = (trow == 5'd10 && !av_s[0]) || (trow == 5'd12 && !av_s[1]) ||
                     (trow == 5'd14 && !av_s[2]) || (trow == 5'd16 && !av_s[3]) ||
                     (trow == 5'd18 && av_s != 4'd0);
wire       arrow   = tcol == 6'd9 && row_sel && av_s != 4'd0;

always @(posedge clk_pixel) begin
    // stage 1
    lb_ra   <= { yg[4:1], src };
    chr     <= arrow ? 8'h3e : hide ? 8'h20 : txt_q;
    s1_game <= in_game;
    s1_fx   <= xa[3:1];
    s1_fy   <= ya[3:1];
    s1_bar  <= load_s[1] && trow == 5'd22 && tcol < prog_s;
    s1_hi   <= row_sel && av_s != 4'd0;
    // stage 2
    s2_game <= s1_game;
    s2_fx   <= s1_fx;
    s2_bar  <= s1_bar;
    s2_hi   <= s1_hi;
    chr_hi  <= chr[7];
end

jtframe_font u_font(
    .clk    ( clk_pixel             ),
    .ascii  ( chr[6:0] - 7'h20      ),  // font0.hex starts at ASCII 0x20
    .v      ( s1_fy                 ),
    .pxl    ( font_q                )
);

wire        txt_on = font_q[3'd7 - s2_fx] | s2_bar;
wire [11:0] game_rgb = s2_game ? lb_q : 12'd0;
reg  [23:0] rgb;

always @(*) begin
    if( menu_s[1] ) begin
        rgb = txt_on ? ((s2_hi | chr_hi) ? 24'hffd040 : 24'hffffff) : 24'h102040;
    end else begin
        rgb = { {2{game_rgb[11:8]}}, {2{game_rgb[7:4]}}, {2{game_rgb[3:0]}} };
    end
end

// ---------------------------------------------------------------------------
// Audio over HDMI: 48 kHz clock in the pixel domain (25.2 MHz / 525, exact,
// so the ACR values N 6144 / CTS 25200 are exact too), sample handshake with
// the game domain
reg  [9:0] adiv = 0;
reg        clk_audio = 0;
always @(posedge clk_pixel) begin
    adiv <= adiv == 10'd524 ? 10'd0 : adiv + 10'd1;  // 25.2 MHz / 525 = 48 kHz
    if( adiv == 10'd0   ) clk_audio <= 1'b1;
    if( adiv == 10'd262 ) clk_audio <= 1'b0;
end

reg        areq = 0, aack = 0;
reg  [2:0] areq_s = 0, aack_s = 0;
reg signed [15:0] snd_hold, snd_px;
always @(posedge clk) begin
    areq_s <= { areq_s[1:0], areq };
    if( areq_s[2] != aack ) begin
        snd_hold <= snd;
        aack     <= areq_s[2];
    end
end
always @(posedge clk_pixel) begin
    aack_s <= { aack_s[1:0], aack };
    if( adiv == 10'd0 && aack_s[2] == areq ) areq <= ~areq;
    if( aack_s[2] == areq ) snd_px <= snd_hold;
end

wire [2:0] tmds;
wire       tmds_clock;

wire [9:0] frame_width, frame_height, screen_width, screen_height;

// HDMI encoder from UzeTang (plain Verilog, works in Gowin EDA and Yosys)
hdmi_lite #(.START_X(SYNC_X), .START_Y(SYNC_Y)) u_hdmi(
    .clk_pixel_x5       ( clk_tmds      ),
    .clk_pixel          ( clk_pixel     ),
    .clk_audio          ( clk_audio     ),
    .reset              ( hdmi_rst | align_rst ),
    .rgb                ( rgb           ),
    .audio_sample_word0 ( snd_px        ),
    .audio_sample_word1 ( snd_px        ),
    .tmds               ( tmds          ),
    .tmds_clock         ( tmds_clock    ),
    .cx                 ( cx            ),
    .cy                 ( cy            ),
    .frame_width        ( frame_width   ),
    .frame_height       ( frame_height  ),
    .screen_width       ( screen_width  ),
    .screen_height      ( screen_height )
);

// NESTang drives these pins with ELVDS_OBUF in Gowin EDA; the open-source
// flow (Apicula) treats pins 33-40 as true-LVDS pins and needs TLVDS_OBUF.
`ifdef TANG_TLVDS
TLVDS_OBUF u_tmds_buf[3:0](
`else
ELVDS_OBUF u_tmds_buf[3:0](
`endif
    .I  ( { tmds_clock, tmds }          ),
    .O  ( { tmds_clk_p, tmds_d_p }      ),
    .OB ( { tmds_clk_n, tmds_d_n }      )
);

endmodule
