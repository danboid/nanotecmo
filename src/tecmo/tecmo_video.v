// NanoTecmo: video for Tecmo's Rygar / Silkworm / Gemini Wing hardware
//
// Written from MAME's tecmo.cpp / tecmo_spr.cpp (tilemaps, sprite format,
// priorities, palette) and Josh Bassett's MiSTer core (memory layout of the
// graphics ROMs), for the Tang Nano 20K, which has too little block RAM for
// the MiSTer core's two 256x256 sprite frame buffers.
//
// Everything is drawn one line ahead into small line buffers:
//   * text layer   32 x 8-pixel words per line   (tecmo_vchar)
//   * fg, bg       33 x 8-pixel words per line   (tecmo_vscroll)
//   * sprites      256 pixels per line, in even and odd halves (tecmo_vobj)
// During line Y the engines draw line Y+1 into the other half of each
// buffer, so they have a whole line (~3000 clocks at 48 MHz) for it, and
// the SDRAM latency only has to fit in that, not in a fixed pixel slot.
//
// Screen: 384 x 264 pixels per frame, 256 x 224 visible (lines 16-239), as
// MAME. Lines and pixels are numbered as in MAME.
//
// Flip screen (cocktail mode): every layer is mirrored in x and y, with
// MAME's scroll offsets for flipped tilemaps (dx = 256+48).

module tecmo_video(
    input             rst,
    input             clk,
    input             pxl_cen,
    input       [1:0] vtype,        // 0 = Rygar, 1 = Silkworm, 2 = Gemini Wing / Back Fire
    input             flip,

    // CPU access to the video RAMs (offsets within each area)
    input      [10:0] cpu_addr,
    input       [7:0] cpu_dout,
    input             cpu_we,
    input             txram_cs, fgram_cs, bgram_cs, objram_cs, palram_cs,
    output reg  [7:0] dout,

    input       [8:0] fg_sx, bg_sx,
    input       [7:0] fg_sy, bg_sy,

    // graphics ROMs, 32-bit words = one row of 8 pixels
    output     [12:0] char_addr,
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

    output reg  [3:0] red, green, blue,
    output reg        LHBL, LVBL,
    output reg        HS, VS,
    output     [8:0]  vdump,        // current line (for the interrupt)
    output            late          // an engine had not finished its line (debug)
);

// ---------------------------------------------------------------------------
// Timing
reg  [8:0] hcnt = 0, vcnt = 0;
wire       h_last = hcnt == 9'd383;
reg        line_go = 0;
assign vdump = vcnt;

always @(posedge clk) begin
    if( rst ) begin
        hcnt <= 0;
        vcnt <= 0;
    end else if( pxl_cen ) begin
        hcnt <= h_last ? 9'd0 : hcnt + 9'd1;
        if( h_last ) vcnt <= vcnt == 9'd263 ? 9'd0 : vcnt + 9'd1;
    end
    line_go <= pxl_cen & h_last & ~rst;
end

// the line drawn while vcnt is displayed
wire [8:0] ry   = vcnt == 9'd263 ? 9'd0 : vcnt + 9'd1;
wire       rgo  = line_go && ry >= 9'd16 && ry < 9'd240;
wire [7:0] ly   = flip ? ~ry[7:0] : ry[7:0];     // line in unflipped coordinates
wire       wbuf = ry[0];
wire       rbuf = vcnt[0];

// scroll for this line; MAME: tilemap x = screen x + scroll + 48, or for a
// flipped screen 463 - screen x + scroll = mirrored x + scroll + 208
wire [8:0] fg_sxe = fg_sx + (flip ? 9'd208 : 9'd48);
wire [8:0] bg_sxe = bg_sx + (flip ? 9'd208 : 9'd48);
reg  [8:0] fg_sxl[0:1], bg_sxl[0:1];
always @(posedge clk) if( rgo ) begin
    fg_sxl[wbuf] <= fg_sxe;
    bg_sxl[wbuf] <= bg_sxe;
end

// ---------------------------------------------------------------------------
// Video RAMs. Port A: CPU, port B: line engines / palette.
// tx: 0x000-0x3ff tile codes, 0x400-0x7ff attributes
// fg, bg: 0x000-0x1ff codes, 0x200-0x3ff attributes
// sprites, palette: split in even and odd bytes
wire [9:0] txv_addr;
wire [8:0] fgv_addr, bgv_addr;
wire [9:0] objv_addr;
wire [9:0] pal_addr;
wire [7:0] tx_code, tx_attr, fg_code, fg_attr, bg_code, bg_attr;
wire [7:0] obj_even, obj_odd, pal_even, pal_odd;
wire [7:0] txc_q, txa_q, fgc_q, fga_q, bgc_q, bga_q, obje_q, objo_q, pale_q, palo_q;

tecmo_dpram #(.AW(10)) u_txc( .clk(clk), .a_addr(cpu_addr[9:0]), .a_din(cpu_dout), .a_we(cpu_we & txram_cs & ~cpu_addr[10]), .a_dout(txc_q), .b_addr(txv_addr), .b_dout(tx_code) );
tecmo_dpram #(.AW(10)) u_txa( .clk(clk), .a_addr(cpu_addr[9:0]), .a_din(cpu_dout), .a_we(cpu_we & txram_cs &  cpu_addr[10]), .a_dout(txa_q), .b_addr(txv_addr), .b_dout(tx_attr) );
tecmo_dpram #(.AW( 9)) u_fgc( .clk(clk), .a_addr(cpu_addr[8:0]), .a_din(cpu_dout), .a_we(cpu_we & fgram_cs & ~cpu_addr[9]),  .a_dout(fgc_q), .b_addr(fgv_addr), .b_dout(fg_code) );
tecmo_dpram #(.AW( 9)) u_fga( .clk(clk), .a_addr(cpu_addr[8:0]), .a_din(cpu_dout), .a_we(cpu_we & fgram_cs &  cpu_addr[9]),  .a_dout(fga_q), .b_addr(fgv_addr), .b_dout(fg_attr) );
tecmo_dpram #(.AW( 9)) u_bgc( .clk(clk), .a_addr(cpu_addr[8:0]), .a_din(cpu_dout), .a_we(cpu_we & bgram_cs & ~cpu_addr[9]),  .a_dout(bgc_q), .b_addr(bgv_addr), .b_dout(bg_code) );
tecmo_dpram #(.AW( 9)) u_bga( .clk(clk), .a_addr(cpu_addr[8:0]), .a_din(cpu_dout), .a_we(cpu_we & bgram_cs &  cpu_addr[9]),  .a_dout(bga_q), .b_addr(bgv_addr), .b_dout(bg_attr) );
tecmo_dpram #(.AW(10)) u_obje(.clk(clk), .a_addr(cpu_addr[10:1]),.a_din(cpu_dout), .a_we(cpu_we & objram_cs & ~cpu_addr[0]), .a_dout(obje_q),.b_addr(objv_addr),.b_dout(obj_even) );
tecmo_dpram #(.AW(10)) u_objo(.clk(clk), .a_addr(cpu_addr[10:1]),.a_din(cpu_dout), .a_we(cpu_we & objram_cs &  cpu_addr[0]), .a_dout(objo_q),.b_addr(objv_addr),.b_dout(obj_odd ) );
tecmo_dpram #(.AW(10)) u_pale(.clk(clk), .a_addr(cpu_addr[10:1]),.a_din(cpu_dout), .a_we(cpu_we & palram_cs & ~cpu_addr[0]), .a_dout(pale_q),.b_addr(pal_addr), .b_dout(pal_even) );
tecmo_dpram #(.AW(10)) u_palo(.clk(clk), .a_addr(cpu_addr[10:1]),.a_din(cpu_dout), .a_we(cpu_we & palram_cs &  cpu_addr[0]), .a_dout(palo_q),.b_addr(pal_addr), .b_dout(pal_odd ) );

always @(*) begin
    dout = 8'd0;
    if( txram_cs  ) dout = cpu_addr[10] ? txa_q : txc_q;
    if( fgram_cs ) dout = cpu_addr[9]  ? fga_q : fgc_q;
    if( bgram_cs ) dout = cpu_addr[9]  ? bga_q : bgc_q;
    if( objram_cs ) dout = cpu_addr[0]  ? objo_q : obje_q;
    if( palram_cs ) dout = cpu_addr[0]  ? palo_q : pale_q;
end

// ---------------------------------------------------------------------------
// Line engines
wire [5:0]  cbuf_wa;  wire [35:0] cbuf_wd; wire cbuf_we;
wire [6:0]  fbuf_wa;  wire [35:0] fbuf_wd; wire fbuf_we;
wire [6:0]  bbuf_wa;  wire [35:0] bbuf_wd; wire bbuf_we;
wire [7:0]  sbe_wa, sbo_wa; wire [9:0] sbe_wd, sbo_wd; wire sbe_we, sbo_we;
wire        char_busy, fg_busy, bg_busy, obj_busy;

tecmo_vchar u_char(
    .clk(clk), .rst(rst), .start(rgo), .ly(ly), .wbuf(wbuf), .busy(char_busy),
    .vaddr(txv_addr), .vcode(tx_code), .vattr(tx_attr),
    .rom_addr(char_addr), .rom_cs(char_cs), .rom_ok(char_ok), .rom_data(char_data),
    .lb_addr(cbuf_wa), .lb_din(cbuf_wd), .lb_we(cbuf_we) );

tecmo_vscroll u_fg(
    .clk(clk), .rst(rst), .start(rgo), .ly(ly), .wbuf(wbuf), .busy(fg_busy),
    .sx(fg_sxe), .sy(fg_sy), .gemini(vtype==2'd2),
    .vaddr(fgv_addr), .vcode(fg_code), .vattr(fg_attr),
    .rom_addr(fg_addr), .rom_cs(fg_cs), .rom_ok(fg_ok), .rom_data(fg_data),
    .lb_addr(fbuf_wa), .lb_din(fbuf_wd), .lb_we(fbuf_we) );

tecmo_vscroll u_bg(
    .clk(clk), .rst(rst), .start(rgo), .ly(ly), .wbuf(wbuf), .busy(bg_busy),
    .sx(bg_sxe), .sy(bg_sy), .gemini(vtype==2'd2),
    .vaddr(bgv_addr), .vcode(bg_code), .vattr(bg_attr),
    .rom_addr(bg_addr), .rom_cs(bg_cs), .rom_ok(bg_ok), .rom_data(bg_data),
    .lb_addr(bbuf_wa), .lb_din(bbuf_wd), .lb_we(bbuf_we) );

tecmo_vobj u_obj(
    .clk(clk), .rst(rst), .start(rgo), .ly(ly), .wbuf(wbuf), .busy(obj_busy),
    .rygar(vtype==2'd0),
    .cpu_addr(cpu_addr[10:0]), .cpu_dout(cpu_dout), .cpu_we(cpu_we & objram_cs),
    .saddr(objv_addr), .seven(obj_even), .sodd(obj_odd),
    .rom_addr(obj_addr), .rom_cs(obj_cs), .rom_ok(obj_ok), .rom_data(obj_data),
    .lbe_addr(sbe_wa), .lbe_din(sbe_wd), .lbe_we(sbe_we),
    .lbo_addr(sbo_wa), .lbo_din(sbo_wd), .lbo_we(sbo_we) );

assign late = rgo & (char_busy | fg_busy | bg_busy | obj_busy);

// ---------------------------------------------------------------------------
// Line buffers and pixel output
wire [7:0] xd  = flip ? ~hcnt[7:0] : hcnt[7:0];
wire [8:0] fgx = { 1'b0, xd } + fg_sxl[rbuf];
wire [8:0] bgx = { 1'b0, xd } + bg_sxl[rbuf];
wire [35:0] cbuf_q, fbuf_q, bbuf_q;
wire  [9:0] sbe_q, sbo_q;
wire  [9:0] sbuf_q = xd[0] ? sbo_q : sbe_q;

tecmo_sdpram #(.AW(6),.DW(36)) u_cbuf( .clk(clk), .wr_addr(cbuf_wa), .din(cbuf_wd), .we(cbuf_we), .rd_addr({rbuf, xd[7:3]}),  .dout(cbuf_q) );
tecmo_sdpram #(.AW(7),.DW(36)) u_fbuf( .clk(clk), .wr_addr(fbuf_wa), .din(fbuf_wd), .we(fbuf_we), .rd_addr({rbuf, fgx[8:3]}), .dout(fbuf_q) );
tecmo_sdpram #(.AW(7),.DW(36)) u_bbuf( .clk(clk), .wr_addr(bbuf_wa), .din(bbuf_wd), .we(bbuf_we), .rd_addr({rbuf, bgx[8:3]}), .dout(bbuf_q) );
// sprite line buffer in even and odd pixels (the writer puts two a clock)
tecmo_sdpram #(.AW(8),.DW(10)) u_sbe ( .clk(clk), .wr_addr(sbe_wa), .din(sbe_wd), .we(sbe_we), .rd_addr({rbuf, xd[7:1]}), .dout(sbe_q) );
tecmo_sdpram #(.AW(8),.DW(10)) u_sbo ( .clk(clk), .wr_addr(sbo_wa), .din(sbo_wd), .we(sbo_we), .rd_addr({rbuf, xd[7:1]}), .dout(sbo_q) );

// pixel n of a row word: bits 31-4n..28-4n
function [3:0] nib(input [31:0] w, input [2:0] n);
    nib = w[ {~n, 2'b11} -: 4 ];
endfunction

reg  [3:0] cen_d = 0;
reg  [7:0] tx_px, fg_px, bg_px, obj_px;
reg  [1:0] obj_pri;
reg  [9:0] pal_a;
reg [11:0] rgb_nx;

always @(posedge clk) begin
    cen_d <= { cen_d[2:0], pxl_cen };
    if( cen_d[1] ) begin    // line buffer data for hcnt ready
        tx_px   <= { cbuf_q[35:32], nib(cbuf_q[31:0], xd[2:0])  };
        fg_px   <= { fbuf_q[35:32], nib(fbuf_q[31:0], fgx[2:0]) };
        bg_px   <= { bbuf_q[35:32], nib(bbuf_q[31:0], bgx[2:0]) };
        obj_px  <= sbuf_q[7:0];
        obj_pri <= sbuf_q[9:8];
    end
    if( cen_d[3] ) rgb_nx <= { pal_odd[7:4], pal_odd[3:0], pal_even[3:0] };   // xBRG_444, big endian
end

// Layer priority, as MAME: bg, fg and text are drawn in that order, then
// the sprites with priority 0 above everything, 1 below text, 2 below text
// and fg, 3 below all three. Between sprites, the first one MAME draws at a
// pixel (the highest entry) takes it, shown or hidden by its own priority,
// and no later sprite can draw there; the line buffer holds that sprite.
wire tx_op = tx_px[3:0] != 0, fg_op = fg_px[3:0] != 0, bg_op = bg_px[3:0] != 0, obj_op = obj_px[3:0] != 0;
localparam [9:0] FILL = 10'h100;
reg [9:0] mux;
always @(*) begin
    case( obj_pri )
        2'd0: mux = obj_op ? {2'd0,obj_px} : tx_op ? {2'd1,tx_px} : fg_op ? {2'd2,fg_px} : bg_op ? {2'd3,bg_px} : FILL;
        2'd1: mux = tx_op ? {2'd1,tx_px} : obj_op ? {2'd0,obj_px} : fg_op ? {2'd2,fg_px} : bg_op ? {2'd3,bg_px} : FILL;
        2'd2: mux = tx_op ? {2'd1,tx_px} : fg_op ? {2'd2,fg_px} : obj_op ? {2'd0,obj_px} : bg_op ? {2'd3,bg_px} : FILL;
        2'd3: mux = tx_op ? {2'd1,tx_px} : fg_op ? {2'd2,fg_px} : bg_op ? {2'd3,bg_px} : obj_op ? {2'd0,obj_px} : FILL;
    endcase
end
assign pal_addr = mux;

// outputs: at each pixel clock, the colour of the previous pixel together
// with its blanking signals
always @(posedge clk) begin
    if( pxl_cen ) begin
        LHBL <= hcnt < 9'd256;
        LVBL <= vcnt >= 9'd16 && vcnt < 9'd240;
        HS   <= hcnt >= 9'd296 && hcnt < 9'd328;
        VS   <= vcnt >= 9'd248 && vcnt < 9'd256;
        { red, green, blue } <= (hcnt < 9'd256 && vcnt >= 9'd16 && vcnt < 9'd240) ? rgb_nx : 12'd0;
    end
end

endmodule

// ---------------------------------------------------------------------------
// Text layer: 32x32 tiles of 8x8, no scroll
module tecmo_vchar(
    input             clk,
    input             rst,
    input             start,
    input       [7:0] ly,
    input             wbuf,
    output            busy,
    output reg  [9:0] vaddr,
    input       [7:0] vcode,
    input       [7:0] vattr,
    output reg [12:0] rom_addr,
    output reg        rom_cs,
    input             rom_ok,
    input      [31:0] rom_data,
    output reg  [5:0] lb_addr,
    output reg [35:0] lb_din,
    output reg        lb_we
);
localparam IDLE=0, VWAIT=1, VDATA=2, ROM=3;
reg [1:0] st = IDLE;
reg [4:0] col;
reg [7:0] y;
reg [3:0] color;
reg       buf_l;
assign busy = st != IDLE;

always @(posedge clk) begin
    lb_we <= 0;
    if( rst ) begin
        st     <= IDLE;
        rom_cs <= 0;
    end else case( st )
        IDLE: if( start ) begin
            y     <= ly;
            buf_l <= wbuf;
            col   <= 0;
            vaddr <= { ly[7:3], 5'd0 };
            st    <= VWAIT;
        end
        VWAIT: st <= VDATA;
        VDATA: begin
            rom_addr <= { vattr[1:0], vcode, y[2:0] };
            color    <= vattr[7:4];
            rom_cs   <= 1;
            st       <= ROM;
        end
        ROM: if( rom_ok ) begin
            rom_cs  <= 0;
            lb_we   <= 1;
            lb_addr <= { buf_l, col };
            lb_din  <= { color, rom_data[7:0], rom_data[15:8], rom_data[23:16], rom_data[31:24] };
            col     <= col + 5'd1;
            vaddr   <= { y[7:3], col + 5'd1 };
            st      <= col == 5'd31 ? IDLE : VWAIT;
        end
    endcase
end
endmodule

// ---------------------------------------------------------------------------
// Scroll layers (fg, bg): 32x16 tiles of 16x16 (a 512x256 map). Each tile
// is four 8x8 tiles: top left, top right, bottom left, bottom right.
// The 33 words (8 pixels each) that cover the screen are drawn, at their
// place in a 64-word (512-pixel) line.
module tecmo_vscroll(
    input             clk,
    input             rst,
    input             start,
    input       [7:0] ly,
    input             wbuf,
    output            busy,
    input       [8:0] sx,       // map x of screen pixel 0
    input       [7:0] sy,
    input             gemini,   // Gemini Wing tile attribute layout
    output reg  [8:0] vaddr,
    input       [7:0] vcode,
    input       [7:0] vattr,
    output reg [15:0] rom_addr,
    output reg        rom_cs,
    input             rom_ok,
    input      [31:0] rom_data,
    output reg  [6:0] lb_addr,
    output reg [35:0] lb_din,
    output reg        lb_we
);
localparam IDLE=0, VWAIT=1, VDATA=2, ROM=3;
reg  [1:0] st = IDLE;
reg  [5:0] w;           // word in the line (tile column, half)
reg  [5:0] n;
reg  [7:0] y;
reg  [3:0] color;
reg [10:0] code;
reg        buf_l;
assign busy = st != IDLE;

// MAME: Rygar/Silkworm code = byte + (attr & 7) << 8, colour = attr >> 4;
// Gemini code = byte + (attr & 0x70) << 4, colour = attr & 15
wire [10:0] dcode  = gemini ? { vattr[6:4], vcode } : { vattr[2:0], vcode };
wire  [3:0] dcolor = gemini ? vattr[3:0] : vattr[7:4];
wire  [7:0] ty0    = ly + sy;

always @(posedge clk) begin
    lb_we <= 0;
    if( rst ) begin
        st     <= IDLE;
        rom_cs <= 0;
    end else case( st )
        IDLE: if( start ) begin
            y     <= ty0;
            buf_l <= wbuf;
            w     <= sx[8:3];
            n     <= 0;
            vaddr <= { ty0[7:4], sx[8:4] };
            st    <= VWAIT;
        end
        VWAIT: st <= VDATA;
        VDATA: begin
            code     <= dcode;
            color    <= dcolor;
            rom_addr <= { dcode, y[3], w[0], y[2:0] };
            rom_cs   <= 1;
            st       <= ROM;
        end
        ROM: if( rom_ok ) begin
            rom_cs  <= 0;
            lb_we   <= 1;
            lb_addr <= { buf_l, w };
            lb_din  <= { color, rom_data[7:0], rom_data[15:8], rom_data[23:16], rom_data[31:24] };
            w       <= w + 6'd1;
            n       <= n + 6'd1;
            if( n == 6'd32 ) st <= IDLE;
            else if( !w[0] ) begin      // second half of the same tile
                rom_addr <= { code, y[3], 1'b1, y[2:0] };
                rom_cs   <= 1;
            end else begin
                vaddr <= { y[7:4], w[5:1] + 5'd1 };
                st    <= VWAIT;
            end
        end
    endcase
end
endmodule

// ---------------------------------------------------------------------------
// Sprites. 256 entries of 8 bytes (MAME tecmo_spr.cpp, draw_sprites_8bit):
//   0: 7-3 tile bank (Rygar 7-4), 2 enable, 1 flip y, 0 flip x
//   1: tile    2: 1-0 size (8, 16, 32, 64)
//   3: 7-6 priority, 5 y bit 8, 4 x bit 8, 3-0 colour
//   4: y   5: x
// MAME draws entry 255 first, and with its priority drawing the first
// sprite drawn at a pixel keeps it (drawgfx prio_transpen: the pixel's
// priority becomes 31, which every sprite's mask hides): entry 255 is on
// top. Here the entries are drawn from 0 to 255 into the line buffer, each
// pixel overwriting the last, with the same result.
//
// Three stages, so that a busy line (Silk Worm's title zoom has ~37 sprites
// and ~145 8-pixel words on some lines) fits in one line time:
//   * the scanner tests one entry a clock (from a shadow copy of the y,
//     size and enable bits), reads those on the line in full and queues
//     them in a 4-entry FIFO;
//   * the drawer takes them from the FIFO and requests each 8-pixel row
//     from the ROM; a row that arrives is moved to a holding register at
//     once, so the next request goes out while it is still being written;
//   * the writer puts 2 pixels a clock into the line buffer, which is split
//     in even and odd pixels for that.
module tecmo_vobj(
    input             clk,
    input             rst,
    input             start,
    input       [7:0] ly,
    input             wbuf,
    output            busy,
    input             rygar,
    // CPU writes to the sprite RAM (for the shadow copy)
    input      [10:0] cpu_addr,
    input       [7:0] cpu_dout,
    input             cpu_we,
    output reg  [9:0] saddr,
    input       [7:0] seven,
    input       [7:0] sodd,
    output reg [15:0] rom_addr,
    output reg        rom_cs,
    input             rom_ok,
    input      [31:0] rom_data,
    // line buffer: even and odd pixels, address { buffer, x[7:1] }
    output reg  [7:0] lbe_addr, lbo_addr,
    output reg  [9:0] lbe_din,  lbo_din,     // priority, colour, pixel
    output reg        lbe_we,   lbo_we
);

// ---- scanner
// A shadow copy of each entry's enable, size and y (bytes 0, 2, 3, 4),
// written along with the sprite RAM, lets the scanner test one entry a clock
// (about 260 clocks a line); only the entries on the line are then read in
// full (6 clocks). Reading every entry in full took ~1540 clocks, and when
// the sprites on a line were near the end of the list the drawer only got
// them late in the line.
reg        en_m[0:255];
reg  [1:0] sz_m[0:255];
reg        yh_m[0:255];
reg  [7:0] y_m [0:255];
always @(posedge clk) if( cpu_we && cpu_addr[2:0]==3'd0 ) en_m[cpu_addr[10:3]] <= cpu_dout[2];
always @(posedge clk) if( cpu_we && cpu_addr[2:0]==3'd2 ) sz_m[cpu_addr[10:3]] <= cpu_dout[1:0];
always @(posedge clk) if( cpu_we && cpu_addr[2:0]==3'd3 ) yh_m[cpu_addr[10:3]] <= cpu_dout[5];
always @(posedge clk) if( cpu_we && cpu_addr[2:0]==3'd4 ) y_m [cpu_addr[10:3]] <= cpu_dout;

reg  [8:0] scan_a;          // entry being read from the shadow copy
reg        q_en, q_yh, q_v;
reg  [1:0] q_sz;
reg  [7:0] q_y, q_idx;
always @(posedge clk) begin
    q_en  <= en_m[scan_a[7:0]];
    q_sz  <= sz_m[scan_a[7:0]];
    q_yh  <= yh_m[scan_a[7:0]];
    q_y   <= y_m [scan_a[7:0]];
    q_idx <= scan_a[7:0];
end

localparam S_IDLE=0, S_A1=1, S_A2=2, S_L1=3, S_L2=4, S_EVAL=5, S_PUSH=6, S_SCAN=7;
reg  [2:0] sst = S_IDLE;
reg  [7:0] idx;
reg  [7:0] b0, b1, b2, b3, b4, b5;
reg  [7:0] y;
reg        buf_l;

wire  [8:0] q_dy  = { 1'b0, y } - { q_yh, q_y };
wire        q_vis = q_en && q_dy < ( 9'd8 << q_sz );

wire  [8:0] ypos  = { b3[5], b4 };
wire  [8:0] dy    = { 1'b0, y } - ypos;
wire  [1:0] size  = b2[1:0];
wire  [6:0] sz_px = 7'd8 << size;
wire        vis   = b0[2] && dy < { 2'd0, sz_px };
wire  [5:0] row   = b0[1] ? sz_px[5:0] - 6'd1 - dy[5:0] : dy[5:0];
wire [12:0] code_raw = rygar ? { 1'b0, b0[7:4], b1 } : { b0[7:3], b1 };
wire [12:0] code_msk = code_raw & ~((13'd1 << {size, 1'b0}) - 13'd1);

// FIFO entry: buffer, code, row, size, x, flip x, priority + colour
localparam FW = 1+13+6+2+9+1+6;
reg  [FW-1:0] fifo[0:3];
reg     [1:0] f_wr = 0, f_rd = 0;
reg     [2:0] f_cnt = 0;
wire          f_full  = f_cnt[2];
wire          f_empty = f_cnt == 3'd0;
wire          f_push  = sst == S_PUSH && !f_full;
wire          f_pop;

always @(posedge clk) begin
    if( rst ) begin
        sst <= S_IDLE;
        q_v <= 0;
    end else begin
        case( sst )
            S_IDLE: if( start ) begin
                y      <= ly;
                buf_l  <= wbuf;
                scan_a <= 9'd0;
                q_v    <= 0;
                sst    <= S_SCAN;
            end
            S_SCAN: if( q_v && q_vis ) begin      // on the line: read it in full
                idx   <= q_idx;
                saddr <= { q_idx, 2'd0 };
                q_v   <= 0;
                sst   <= S_A1;
            end else if( q_v && q_idx == 8'd255 ) begin
                q_v   <= 0;
                sst   <= S_IDLE;
            end else begin
                q_v    <= !scan_a[8];
                if( !scan_a[8] ) scan_a <= scan_a + 9'd1;
            end
            S_A1: begin saddr <= { idx, 2'd1 }; sst <= S_A2; end
            S_A2: begin saddr <= { idx, 2'd2 }; b0 <= seven; b1 <= sodd; sst <= S_L1; end
            S_L1: begin b2 <= seven; b3 <= sodd; sst <= S_L2; end
            S_L2: begin b4 <= seven; b5 <= sodd; sst <= S_EVAL; end
            S_EVAL, S_PUSH: if( sst == S_EVAL && vis ) begin
                sst <= S_PUSH;
            end else if( sst == S_EVAL || f_push ) begin
                if( idx == 8'd255 ) sst <= S_IDLE;
                else begin
                    scan_a <= { 1'b0, idx } + 9'd1;
                    sst    <= S_SCAN;
                end
            end
            default: sst <= S_IDLE;
        endcase
    end
end

always @(posedge clk) begin
    if( rst ) begin
        f_wr  <= 0;
        f_rd  <= 0;
        f_cnt <= 0;
    end else begin
        if( f_push ) begin
            fifo[f_wr] <= { buf_l, code_msk, row, size, b3[4], b5, b0[0], b3[7:6], b3[3:0] };
            f_wr <= f_wr + 2'd1;
        end
        if( f_pop ) f_rd <= f_rd + 2'd1;
        f_cnt <= f_cnt + { 2'd0, f_push } - { 2'd0, f_pop };
    end
end

// ---- line buffer clearing (first 128 clocks of each line, both halves)
reg  [7:0] clr_cnt;
reg        clr_busy = 0;
always @(posedge clk) begin
    if( rst ) clr_busy <= 0;
    else if( start ) begin
        clr_busy <= 1;
        clr_cnt  <= 0;
    end else if( clr_busy ) begin
        clr_cnt <= clr_cnt + 8'd1;
        if( clr_cnt == 8'd127 ) clr_busy <= 0;
    end
end

// ---- drawer: requests the rows of the sprite's 8x8 tiles on this line
reg        d_busy = 0;
reg        d_buf;
reg [12:0] d_code;
reg  [5:0] d_row;
reg  [1:0] d_size;
reg  [8:0] d_x;
reg        d_flipx;
reg  [5:0] d_attr;
reg  [2:0] d_s;          // tile slot on screen

// holding register: a fetched row waiting for the writer
reg        h_full = 0;
reg        h_buf;
reg [31:0] h_data;
reg  [8:0] h_x;
reg        h_flipx;
reg  [5:0] h_attr;

// writer
reg        w_busy = 0;
reg        w_buf;
reg  [1:0] w_cnt;
reg [31:0] w_data;
reg  [8:0] w_x;
reg        w_flipx;
reg  [5:0] w_attr;

wire [FW-1:0] f_q = fifo[f_rd];
assign f_pop = !d_busy && !f_empty && !clr_busy;
assign busy  = sst != S_IDLE || !f_empty || d_busy || h_full || w_busy || clr_busy;

wire [2:0] nt     = (3'd1 << d_size) - 3'd1;       // tiles across - 1
wire [2:0] srccol = d_flipx ? nt - d_s : d_s;
wire [2:0] trow   = d_row[5:3];
wire [5:0] lay    = { trow[2], srccol[2], trow[1], srccol[1], trow[0], srccol[0] };
wire [12:0] tile  = d_code | { 7'd0, lay };
// rom_addr is set one clock before rom_cs, so rom_ok refers to it
wire       got    = d_busy && rom_cs && rom_ok && !h_full && rom_addr == { tile, d_row[2:0] };

always @(posedge clk) begin
    if( rst ) begin
        d_busy <= 0;
        rom_cs <= 0;
        h_full <= 0;
    end else begin
        if( f_pop ) begin
            d_busy <= 1;
            { d_buf, d_code, d_row, d_size, d_x, d_flipx, d_attr } <= f_q;
            d_s    <= 0;
        end
        if( d_busy ) begin
            rom_addr <= { tile, d_row[2:0] };
            rom_cs   <= 1;
            if( got ) begin
                rom_cs <= 0;
                d_s    <= d_s + 3'd1;
                d_x    <= d_x + 9'd8;
                if( d_s == nt ) d_busy <= 0;
            end
        end
        if( got ) begin
            h_full  <= 1;
            h_buf   <= d_buf;
            h_data  <= { rom_data[7:0], rom_data[15:8], rom_data[23:16], rom_data[31:24] };
            h_x     <= d_x;
            h_flipx <= d_flipx;
            h_attr  <= d_attr;
        end else if( h_full && !w_busy && !clr_busy ) h_full <= 0;
    end
end

// pixel writes, two a clock (later entries overwrite earlier ones)
wire [3:0] p0 = w_flipx ? w_data[3:0] : w_data[31:28];     // pixel at w_x
wire [3:0] p1 = w_flipx ? w_data[7:4] : w_data[27:24];     // pixel at w_x+1
wire [8:0] x1 = w_x + 9'd1;
// x and x+1 always fall in different halves
wire [3:0] pe = w_x[0] ? p1 : p0;
wire [8:0] xe = w_x[0] ? x1 : w_x;
wire [3:0] po = w_x[0] ? p0 : p1;
wire [8:0] xo = w_x[0] ? w_x : x1;

always @(posedge clk) begin
    lbe_we <= 0;
    lbo_we <= 0;
    if( rst ) begin
        w_busy <= 0;
    end else if( clr_busy ) begin
        lbe_we   <= 1;
        lbo_we   <= 1;
        lbe_addr <= { buf_l, clr_cnt[6:0] };
        lbo_addr <= { buf_l, clr_cnt[6:0] };
        lbe_din  <= 10'd0;
        lbo_din  <= 10'd0;
    end else begin
        if( !w_busy ) begin
            if( h_full ) begin
                w_busy  <= 1;
                w_cnt   <= 0;
                w_buf   <= h_buf;
                w_data  <= h_data;
                w_x     <= h_x;
                w_flipx <= h_flipx;
                w_attr  <= h_attr;
            end
        end else begin
            lbe_we   <= pe != 4'd0 && !xe[8];
            lbe_addr <= { w_buf, xe[7:1] };
            lbe_din  <= { w_attr, pe };
            lbo_we   <= po != 4'd0 && !xo[8];
            lbo_addr <= { w_buf, xo[7:1] };
            lbo_din  <= { w_attr, po };
            w_x    <= w_x + 9'd2;
            w_data <= w_flipx ? { 8'd0, w_data[31:8] } : { w_data[23:0], 8'd0 };
            w_cnt  <= w_cnt + 2'd1;
            if( w_cnt == 2'd3 ) w_busy <= 0;
        end
    end
end

endmodule
