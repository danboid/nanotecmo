`timescale 1ns/1ps
// Game-level simulation of tecmo_game with a ROM model (random latency),
// fast enough to run hundreds of frames. Writes frame_NNNN.ppm (256x224).
//   +rom=<game .rom from tools/mkflash.py --rom-dir-out>  +game=N
//   +frames=N (total)  +every=N (dump period)  +coin=F +start=F (frame numbers)
//   +startlen=N (frames START is held, default 6)  +but=F (fire + right from frame F)
//   +maxlat=N (ROM latency 2..N clocks)  +exact=1 (6 MHz pixel clock, as MAME)
//   +dumpfrom=F +dumpto=F (also dump every frame in F..F)
module tb;
reg clk = 0;
always #10.4167 clk = ~clk;

reg [7:0] rom[0:32'hF8000-1];
reg [7:0] hdr[0:15];
reg [8*256-1:0] romfile;
integer dump_from = -1, dump_to = -1;
integer game_n = 0, frames = 300, every = 50, coin_f = -1, start_f = -1, maxlat = 20, but_f = -1, startlen = 6;
integer fd, i;
initial begin
    if( !$value$plusargs("rom=%s", romfile) ) begin $display("need +rom="); $finish; end
    void'($value$plusargs("game=%d", game_n));
    void'($value$plusargs("frames=%d", frames));
    void'($value$plusargs("every=%d", every));
    void'($value$plusargs("coin=%d", coin_f));
    void'($value$plusargs("start=%d", start_f));
    void'($value$plusargs("but=%d", but_f));
    void'($value$plusargs("startlen=%d", startlen));
    void'($value$plusargs("maxlat=%d", maxlat));
    void'($value$plusargs("dumpfrom=%d", dump_from));
    void'($value$plusargs("dumpto=%d", dump_to));
    fd = $fopen(romfile, "rb");
    i = $fread(hdr, fd);          // skip the JTFRAME header
    i = $fread(rom, fd);
    $fclose(fd);
    $display("ROM %0s: %0d bytes, game %0d", romfile, i, game_n);
end

// ~6.08 MHz pixel clock enable: 48 MHz * 396/3125 (frame = 1/60 s), as on
// the board; +exact=1 gives the arcade's 6 MHz (48/8, 59.19 Hz), so that the
// CPUs get as many cycles per frame as in MAME and frames can be compared
// one for one over long runs.
reg [11:0] pacc = 0;
reg pxl_cen = 0;
integer exact = 0;
initial void'($value$plusargs("exact=%d", exact));
wire [12:0] pnx = {1'b0, pacc} + 13'd396;
reg  [2:0] div8 = 0;
always @(posedge clk) begin
    div8    <= div8 + 3'd1;
    pxl_cen <= exact != 0 ? div8 == 3'd0 : pnx >= 13'd3125;
    pacc    <= pnx >= 13'd3125 ? pnx[11:0] - 12'd3125 : pnx[11:0];
end

reg rst = 1;
initial begin repeat(100) @(posedge clk); rst = 0; end

wire [16:0] main_addr; wire main_cs, main_ok; wire [7:0] main_data;
wire [14:0] snd_addr;  wire snd_cs, snd_ok;   wire [7:0] snd_data;
wire [14:0] pcm_addr;  wire pcm_cs, pcm_ok;   wire [7:0] pcm_data;
wire [12:0] char_addr; wire char_cs, char_ok; wire [31:0] char_data;
wire [15:0] fg_addr;   wire fg_cs, fg_ok;     wire [31:0] fg_data;
wire [15:0] bg_addr;   wire bg_cs, bg_ok;     wire [31:0] bg_data;
wire [15:0] obj_addr;  wire obj_cs, obj_ok;   wire [31:0] obj_data;
wire [3:0] red, green, blue; wire LHBL, LVBL, HS, VS, late;
wire signed [15:0] snd;

reg [1:0] coin = 0, start = 0;
reg [2:0] but1 = 0;
reg [3:0] joy1 = 0;

tecmo_game u_game(
    .rst(rst), .clk(clk), .pxl_cen(pxl_cen), .game(game_n[2:0]),
    .dsw_a(game_n==0 ? 8'h40 : game_n==1 ? 8'h80 : 8'h00),
    .dsw_b(game_n==0 ? 8'h80 : game_n==1 ? 8'h30 : game_n>=3 ? 8'h40 : 8'h00),
    .joy1(joy1), .joy2(4'd0), .but1(but1), .but2(3'd0), .start(start), .coin(coin),
    .red(red), .green(green), .blue(blue), .LHBL(LHBL), .LVBL(LVBL), .HS(HS), .VS(VS), .snd(snd),
    .main_addr(main_addr), .main_cs(main_cs), .main_ok(main_ok), .main_data(main_data),
    .snd_addr(snd_addr), .snd_cs(snd_cs), .snd_ok(snd_ok), .snd_data(snd_data),
    .pcm_addr(pcm_addr), .pcm_cs(pcm_cs), .pcm_ok(pcm_ok), .pcm_data(pcm_data),
    .char_addr(char_addr), .char_cs(char_cs), .char_ok(char_ok), .char_data(char_data),
    .fg_addr(fg_addr), .fg_cs(fg_cs), .fg_ok(fg_ok), .fg_data(fg_data),
    .bg_addr(bg_addr), .bg_cs(bg_cs), .bg_ok(bg_ok), .bg_data(bg_data),
    .obj_addr(obj_addr), .obj_cs(obj_cs), .obj_ok(obj_ok), .obj_data(obj_data),
    .late(late)
);

// ROM ports: byte address of the data = OFF + addr * (DW/8); 32-bit words
// come out as the SDRAM slots give them: {b3, b2, b1, b0}
tb_rom #(.AW(17),.DW(8), .OFF(32'h00000)) r_main(.clk(clk), .addr(main_addr), .cs(main_cs), .ok(main_ok), .data(main_data), .maxlat(maxlat));
tb_rom #(.AW(15),.DW(8), .OFF(32'h20000)) r_snd (.clk(clk), .addr(snd_addr),  .cs(snd_cs),  .ok(snd_ok),  .data(snd_data),  .maxlat(maxlat));
tb_rom #(.AW(15),.DW(8), .OFF(32'h28000)) r_pcm (.clk(clk), .addr(pcm_addr),  .cs(pcm_cs),  .ok(pcm_ok),  .data(pcm_data),  .maxlat(maxlat));
tb_rom #(.AW(13),.DW(32),.OFF(32'h30000)) r_char(.clk(clk), .addr(char_addr), .cs(char_cs), .ok(char_ok), .data(char_data), .maxlat(maxlat));
tb_rom #(.AW(16),.DW(32),.OFF(32'h38000)) r_fg  (.clk(clk), .addr(fg_addr),   .cs(fg_cs),   .ok(fg_ok),   .data(fg_data),   .maxlat(maxlat));
tb_rom #(.AW(16),.DW(32),.OFF(32'h78000)) r_obj (.clk(clk), .addr(obj_addr),  .cs(obj_cs),  .ok(obj_ok),  .data(obj_data),  .maxlat(maxlat));
tb_rom #(.AW(16),.DW(32),.OFF(32'hB8000)) r_bg  (.clk(clk), .addr(bg_addr),   .cs(bg_cs),   .ok(bg_ok),   .data(bg_data),   .maxlat(maxlat));

// frame grabber
reg [11:0] fb[0:256*224-1];
integer x = 0, y = 0, frame = 0, nlate = 0, k, fo, snd_nz = 0;
reg lhbl_l = 0, lvbl_l = 0;
reg [8*32-1:0] fname;
// sprite engine load per line: sprites handed to the drawer, words drawn
integer obj_n = 0, obj_w = 0;
always @(posedge clk) begin
    if( late ) begin
        nlate = nlate + 1;
        if( nlate <= 200 ) $display("late: frame %0d line %0d busy: text %0d fg %0d bg %0d obj %0d; obj sprites %0d words %0d (scanner at entry %0d)", frame,
            u_game.u_video.ry, u_game.u_video.char_busy, u_game.u_video.fg_busy, u_game.u_video.bg_busy, u_game.u_video.obj_busy,
            obj_n, obj_w, u_game.u_video.u_obj.idx);
    end
    if( u_game.u_video.rgo ) begin obj_n = 0; obj_w = 0; end
    if( u_game.u_video.u_obj.f_push ) obj_n = obj_n + 1;
    if( u_game.u_video.u_obj.w_busy && u_game.u_video.u_obj.w_cnt == 2'd0 ) obj_w = obj_w + 1;
end
always @(posedge clk) begin
    if( snd != 0 ) snd_nz = snd_nz + 1;
    if( pxl_cen ) begin
        lhbl_l <= LHBL; lvbl_l <= LVBL;
        if( LVBL && !lvbl_l ) begin y = 0; x = 0; end
        if( LHBL && LVBL ) begin
            if( x < 256 && y < 224 ) fb[y*256+x] = { red, green, blue };
            x = x + 1;
        end
        if( !LHBL && lhbl_l ) begin x = 0; if( LVBL ) y = y + 1; end
        if( !LVBL && lvbl_l ) begin
            frame = frame + 1;
            if( frame % every == 0 || (frame >= dump_from && frame <= dump_to) ) begin
                $sformat(fname, "frame_%04d.ppm", frame);
                fo = $fopen(fname, "wb");
                $fwrite(fo, "P6\n256 224\n255\n");
                for( k=0; k<256*224; k=k+1 )
                    $fwrite(fo, "%c%c%c", {fb[k][11:8],fb[k][11:8]}, {fb[k][7:4],fb[k][7:4]}, {fb[k][3:0],fb[k][3:0]});
                $fclose(fo);
                $display("frame %0d  late=%0d  sound nonzero clks=%0d", frame, nlate, snd_nz);
            end
            coin[0]  <= frame >= coin_f  && frame < coin_f + 6;
            start[0] <= frame >= start_f && frame < start_f + startlen;
            but1[0]  <= but_f >= 0 && frame >= but_f && (frame % 16) < 8;
            joy1[0]  <= but_f >= 0 && frame >= but_f;      // right
            if( frame == frames ) $finish;
        end
    end
end

`ifdef DUMPSND
integer sfd; initial sfd = $fopen("snd.raw", "wb");
reg [9:0] sdiv = 0;
always @(posedge clk) begin sdiv <= sdiv == 999 ? 0 : sdiv + 1; if( sdiv == 0 ) $fwrite(sfd, "%c%c", snd[7:0], snd[15:8]); end
`endif
endmodule

module tb_rom #(parameter AW=8, DW=8, OFF=0)(
    input clk, input [AW-1:0] addr, input cs, output ok, output reg [DW-1:0] data, input integer maxlat
);
reg [AW-1:0] served = 0;
reg valid = 0;
integer cnt = 0;
reg [AW-1:0] pend = 0;
reg busy = 0;
assign ok = cs && valid && served == addr && !busy;
integer b;
always @(posedge clk) begin
    if( cs && !(valid && served == addr) && !busy ) begin
        busy <= 1; pend <= addr; cnt <= 2 + ($urandom % (maxlat > 2 ? maxlat - 1 : 1));
    end
    if( busy ) begin
        if( cnt <= 1 ) begin
            busy <= 0; valid <= 1; served <= pend;
            if( DW == 8 ) data <= tb.rom[OFF + pend];
            else begin
                b = OFF + pend*4;
                data <= { tb.rom[b+3], tb.rom[b+2], tb.rom[b+1], tb.rom[b] };
            end
        end else cnt <= cnt - 1;
    end
end
endmodule
