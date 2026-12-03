`timescale 1ns/1ps
// Timing-mode Verilator test of the complete Tang build with the real game:
// power-up -> menu -> DOWN x SLOT -> START -> the flash loader copies the
// game from the nanotecmo_roms.bin image (flash.hex) into the SDRAM model ->
// the game runs. HDMI frames are written as PPM files.
module tb;
reg sys_clk=0;
always #18.5185 sys_clk = ~sys_clk;

wire [2:0] tmds_d_p, tmds_d_n; wire tmds_clk_p, tmds_clk_n;
wire joy1_strb, joy1_clk, joy2_strb, joy2_clk, joy1_data, joy2_data;
wire fcs, fclk, fmosi, fwp, fhold; reg fmiso=1;
wire [1:0] led; wire hp_bck, hp_ws, hp_din, pa_en;
wire sdram_clk, cke, ncs, ncas, nras, nwe; wire [31:0] dq; wire [10:0] sa; wire [1:0] sba; wire [3:0] dqm;
wire [15:0] sim_din;

nanotecmo dut(
    .sys_clk(sys_clk),
    .tmds_d_p(tmds_d_p), .tmds_d_n(tmds_d_n), .tmds_clk_p(tmds_clk_p), .tmds_clk_n(tmds_clk_n),
    .joy1_strb(joy1_strb), .joy1_clk(joy1_clk), .joy1_data(joy1_data),
    .joy2_strb(joy2_strb), .joy2_clk(joy2_clk), .joy2_data(joy2_data),
    .flash_spi_cs_n(fcs), .flash_spi_clk(fclk), .flash_spi_mosi(fmosi), .flash_spi_miso(fmiso),
    .flash_spi_wp_n(fwp), .flash_spi_hold_n(fhold), .led(led),
    .hp_bck(hp_bck), .hp_ws(hp_ws), .hp_din(hp_din), .pa_en(pa_en),
    .O_sdram_clk(sdram_clk), .O_sdram_cke(cke), .O_sdram_cs_n(ncs), .O_sdram_cas_n(ncas), .O_sdram_ras_n(nras),
    .O_sdram_wen_n(nwe), .IO_sdram_dq(dq), .O_sdram_addr(sa), .O_sdram_ba(sba), .O_sdram_dqm(dqm),
    .sim_sdram_din(sim_din));

vsdram_model u_sdram(.clk(sdram_clk), .cke(cke), .cs_n(ncs), .ras_n(nras), .cas_n(ncas), .we_n(nwe),
    .addr(sa), .ba(sba), .dqm(dqm), .dq(dq), .sim_din(sim_din));

// ---- SNES pad 1 (4021 shift registers). [11:0] = R L X A RT LT DN UP START SELECT Y B
reg [11:0] btn1=0;
reg [15:0] sh1=16'hffff;
always @(posedge joy1_strb or posedge joy1_clk)
    if( joy1_strb ) sh1 <= {4'hf, ~btn1[11], ~btn1[10], ~btn1[9], ~btn1[8], ~btn1[7], ~btn1[6],
                               ~btn1[5], ~btn1[4], ~btn1[3], ~btn1[2], ~btn1[1], ~btn1[0]};
    else sh1 <= {1'b1, sh1[15:1]};
assign joy1_data = sh1[0];
assign joy2_data = 1'b1;

// ---- SPI flash: flash.hex holds bytes from 0x100000 (up to 4 MB)
reg [7:0] flash [0:24'h3FFFFF];
integer fi;
initial begin
    for( fi=0; fi<24'h400000; fi=fi+1 ) flash[fi] = 8'hff;
    $readmemh("flash.hex", flash);
end
function [7:0] fbyte(input [23:0] a);
    fbyte = (a >= 24'h100000 && a < 24'h500000) ? flash[a-24'h100000] : 8'hff;
endfunction
reg [31:0] fsh=0; reg [5:0] fbits=0; reg [23:0] faddr=0; reg fdata_phase=0; reg [7:0] fout=0; reg [3:0] fbit=7;
always @(negedge fcs) begin fbits=0; fdata_phase=0; end
always @(posedge fclk) if( !fcs && !fdata_phase ) begin
    fsh = {fsh[30:0], fmosi}; fbits = fbits+1;
    if( fbits==32 ) begin
        faddr = fsh[23:0]; fdata_phase = 1; fout = fbyte(faddr); fbit = 7;
        $display("%t flash: command %h address %h", $time, fsh[31:24], faddr);
    end
end
always @(negedge fclk) if( !fcs && fdata_phase ) begin
    fmiso <= fout[fbit[2:0]];
    if( fbit==0 ) begin faddr = faddr+1; fout = fbyte(faddr); fbit = 7; end
    else fbit = fbit-1;
end

// ---- frame grabber (hdmi_lite takes the colour of last clock's cx/cy)
reg [23:0] fb [0:640*480-1];
integer coin_f=-1, start_f=-1;
integer frame=0, game_frame=0, fd, k, ncs_main=0, ncs_snd=0, slot=0;
reg [9:0] pcx=0, pcy=0;
reg [8*40-1:0] fname;
integer nalign=0;
always @(posedge dut.clk_pixel) if( dut.u_video.align_rst ) begin
    nalign = nalign + 1;
    $display("%t HDMI re-aligned to the game (%0d)", $time, nalign);
end
always @(posedge dut.clk_pixel) begin
    pcx <= dut.u_video.cx; pcy <= dut.u_video.cy;
    if( pcx < 640 && pcy < 480 ) fb[pcy*640 + {22'd0,pcx}] <= dut.u_video.rgb;
    if( dut.u_video.cx == 0 && dut.u_video.cy == 480 ) begin
        frame = frame + 1;
        if( dut.st == 2'd3 ) game_frame = game_frame + 1;
        if( frame==4 || (game_frame>0 && game_frame%`EVERY==0) ) begin
            $sformat(fname, "vframe_%04d.ppm", game_frame);
            fd = $fopen(fname, "wb");
            $fwrite(fd, "P6\n640 480\n255\n");
            for( k=0; k<640*480; k=k+1 ) $fwrite(fd, "%c%c%c", fb[k][23:16], fb[k][15:8], fb[k][7:0]);
            $fclose(fd);
            $display("%t frame %0d (game frame %0d) state=%0d game=%0d sound nonzero clks=%0d max=%0d main ROM reads=%0d sound ROM reads=%0d bank0 acks=%0d late=%0d led=%b", $time, frame, game_frame, dut.st, dut.game, snd_nz, snd_max, ncs_main, ncs_snd, nba0, nlate, dut.led);
        end
        ncs_main = 0;
        ncs_snd  = 0;
    end
end
always @(posedge dut.clk) if( dut.u_game.main_cs && dut.u_game.main_ok ) ncs_main = ncs_main + 1;

always @(posedge dut.clk) if( dut.u_game.snd_cs && dut.u_game.snd_ok ) ncs_snd = ncs_snd + 1;
integer nba0=0, nlate=0;
integer snd_max=0, snd_nz=0;
always @(posedge dut.clk) if( dut.st==3 ) begin if( dut.snd != 0 ) snd_nz=snd_nz+1; if( $signed(dut.snd) > snd_max ) snd_max=$signed(dut.snd); if( dut.game_late ) nlate=nlate+1; end
always @(posedge dut.clk) if( dut.ba_rd[0] && dut.ba_ack[0] ) nba0 = nba0 + 1;

// sprite ROM latency (clocks from request to data) and late lines
integer obj_req=0, obj_wait=0, obj_max=0, obj_cur=0;
always @(posedge dut.clk) begin
    if( dut.u_game.u_game.u_video.u_obj.rom_cs ) begin
        obj_cur = obj_cur + 1;
        if( dut.u_game.u_game.u_video.u_obj.got ) begin
            obj_req = obj_req + 1; obj_wait = obj_wait + obj_cur;
            if( obj_cur > obj_max ) obj_max = obj_cur;
            obj_cur = 0;
        end
    end
    if( dut.st==3 && dut.game_late && nlate < 100 )
        $display("%t late: game frame %0d line %0d (obj busy %0d)", $time, game_frame, dut.u_game.u_game.u_video.ry, dut.u_game.u_game.u_video.obj_busy);
end
always @(posedge dut.clk_pixel) if( dut.u_video.cx == 0 && dut.u_video.cy == 480 && game_frame>0 && game_frame%`EVERY==0 )
    $display("   sprite ROM reads %0d, average %0d.%0d clocks, longest %0d", obj_req, obj_req ? obj_wait/obj_req : 0, obj_req ? (obj_wait*10/obj_req)%10 : 0, obj_max);

initial begin
    wait( dut.cal_started && !dut.cal_busy && !dut.cal_sweep );
    $display("%t SDRAM calibration: good=%b setting=%0d", $time, dut.cal_good, dut.cal_setting);
    wait( dut.st == 3'd0 );                         // menu (all slots probed)
    $display("%t menu: games in flash %b", $time, dut.avail);
    repeat(4000000) @(posedge dut.clk);             // let the pad scanner see the buttons released
    if( !$value$plusargs("slot=%d", slot) ) slot = 0;
    repeat(slot) begin                              // DOWN to the game
        btn1[5] = 1; repeat(1000000) @(posedge dut.clk);
        btn1[5] = 0; repeat(1000000) @(posedge dut.clk);
    end
    $display("%t menu: selected slot %0d", $time, dut.sel);
    btn1[3] = 1;                                    // START: load the selected game
    wait( dut.st == 2'd1 ); $display("%t loading started", $time);
    btn1[3] = 0;
    wait( dut.st == 2'd3 ); $display("%t game %0d running, dipsw=%h", $time, dut.game, dut.dipsw);
    wait( game_frame == 2 );
    $display("%t inputs: joy1 %b joy2 %b but1 %b but2 %b start %b coin %b (pads connected %b%b)", $time,
        dut.joy1, dut.joy2, dut.but1, dut.but2, dut.start_btn, dut.coin, dut.pad2_conn, dut.pad1_conn);
    // +coin=F inserts a coin (pad 1 SELECT) at game frame F, +start=F presses
    // pad 1 START at game frame F (both held for 6 frames)
    fork
        if( $value$plusargs("coin=%d", coin_f) ) begin
            wait( game_frame == coin_f ); btn1[2] = 1;
            wait( game_frame == coin_f + 6 ); btn1[2] = 0;
            $display("%t coin inserted", $time);
        end
        if( $value$plusargs("start=%d", start_f) ) begin
            wait( game_frame == start_f ); btn1[3] = 1;
            wait( game_frame == start_f + 6 ); btn1[3] = 0;
            $display("%t START pressed", $time);
        end
    join_none
    wait( game_frame == `GAMEFRAMES );
    $display("done");
    $finish;
end
endmodule
