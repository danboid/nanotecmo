// NanoTecmo: connects tecmo_game to the JTFRAME SDRAM controller and
// download logic, in the style of the game_sdram.v files that JTFRAME's
// "jtframe mem" tool generates (written by hand, as in NanoTrojan).
//
// ROM image (.rom from tools/mkflash.py): a 16-byte JTFRAME header
// (byte 0 = game number) and then, by SDRAM bank:
//   bank 0  0x00000  main CPU   0x20000 (program 0-bfff, banks at 10000)
//   bank 1  0x20000  sound CPU  0x08000
//           0x28000  ADPCM      0x08000
//           0x30000  text tiles 0x08000
//   bank 2  0x38000  fg tiles   0x40000
//           0x78000  sprites    0x40000
//   bank 3  0xB8000  bg tiles   0x40000   (end 0xF8000)
// Graphics are read as 32-bit words (one 8-pixel row); the main, sound and
// ADPCM ROMs as bytes.

module tecmo_game_sdram(
    input             rst,
    input             clk,
    input             pxl_cen,

    input       [7:0] dsw_a, dsw_b,
    input       [3:0] joy1, joy2,
    input       [2:0] but1, but2,
    input       [1:0] start, coin,

    output      [3:0] red, green, blue,
    output            LHBL, LVBL, HS, VS,
    output signed [15:0] snd,
    output      [2:0] game,
    output            late,

    // flash loader
    input      [25:0] ioctl_addr,
    input       [7:0] ioctl_dout,
    input             ioctl_wr,
    input             ioctl_rom,
    output            dwnld_busy,

    // SDRAM controller
    output     [21:0] ba0_addr, ba1_addr, ba2_addr, ba3_addr,
    output      [3:0] ba_rd, ba_wr,
    output     [15:0] ba0_din, ba1_din, ba2_din, ba3_din,
    output      [1:0] ba0_dsn, ba1_dsn, ba2_dsn, ba3_dsn,
    input       [3:0] ba_ack, ba_rdy, ba_dst, ba_dok,
    input      [15:0] data_read,

    output     [21:0] prog_addr,
    output     [15:0] prog_data,
    output      [1:0] prog_mask,
    output      [1:0] prog_ba,
    output            prog_we,
    output            prog_rd,
    input             prog_ack,
    input             prog_dst,
    input             prog_dok,
    input             prog_rdy
);

localparam SDRAMW = 23;
localparam [26:0] BA1_START = 27'h20000,
                  BA2_START = 27'h38000,
                  BA3_START = 27'hB8000;

// slot offsets within a bank, in 16-bit words
localparam [21:0] PCM_OFFSET  = (27'h28000 - BA1_START) >> 1,
                  CHAR_OFFSET = (27'h30000 - BA1_START) >> 1,
                  OBJ_OFFSET  = (27'h78000 - BA2_START) >> 1;

wire [16:0] main_addr; wire [7:0] main_data; wire main_cs, main_ok;
wire [14:0] snd_addr;  wire [7:0] snd_data;  wire snd_cs,  snd_ok;
wire [14:0] pcm_addr;  wire [7:0] pcm_data;  wire pcm_cs,  pcm_ok;
wire [12:0] char_addr; wire [31:0] char_data; wire char_cs, char_ok;
wire [15:0] fg_addr;   wire [31:0] fg_data;   wire fg_cs,   fg_ok;
wire [15:0] obj_addr;  wire [31:0] obj_data;  wire obj_cs,  obj_ok;
wire [15:0] bg_addr;   wire [31:0] bg_data;   wire bg_cs,   bg_ok;

wire        header, prom_we;
wire [ 7:0] pcb_id;
assign game = pcb_id[2:0];

tecmo_game u_game(
    .rst        ( rst       ),
    .clk        ( clk       ),
    .pxl_cen    ( pxl_cen   ),
    .game       ( game      ),
    .dsw_a      ( dsw_a     ),
    .dsw_b      ( dsw_b     ),
    .joy1       ( joy1      ),
    .joy2       ( joy2      ),
    .but1       ( but1      ),
    .but2       ( but2      ),
    .start      ( start     ),
    .coin       ( coin      ),
    .red        ( red       ),
    .green      ( green     ),
    .blue       ( blue      ),
    .LHBL       ( LHBL      ),
    .LVBL       ( LVBL      ),
    .HS         ( HS        ),
    .VS         ( VS        ),
    .snd        ( snd       ),
    .main_addr  ( main_addr ), .main_cs( main_cs ), .main_ok( main_ok ), .main_data( main_data ),
    .snd_addr   ( snd_addr  ), .snd_cs ( snd_cs  ), .snd_ok ( snd_ok  ), .snd_data ( snd_data  ),
    .pcm_addr   ( pcm_addr  ), .pcm_cs ( pcm_cs  ), .pcm_ok ( pcm_ok  ), .pcm_data ( pcm_data  ),
    .char_addr  ( char_addr ), .char_cs( char_cs ), .char_ok( char_ok ), .char_data( char_data ),
    .fg_addr    ( fg_addr   ), .fg_cs  ( fg_cs   ), .fg_ok  ( fg_ok   ), .fg_data  ( fg_data   ),
    .bg_addr    ( bg_addr   ), .bg_cs  ( bg_cs   ), .bg_ok  ( bg_ok   ), .bg_data  ( bg_data   ),
    .obj_addr   ( obj_addr  ), .obj_cs ( obj_cs  ), .obj_ok ( obj_ok  ), .obj_data ( obj_data  ),
    .late       ( late      )
);

// ---------------------------------------------------------------------------
// Download: flash loader -> SDRAM
assign dwnld_busy = ioctl_rom | prom_we | prog_we;

jtframe_dwnld #(
    .SDRAMW    ( SDRAMW    ),
    .HEADER    ( 16        ),
    .BA1_START ( BA1_START ),
    .BA2_START ( BA2_START ),
    .BA3_START ( BA3_START ),
    .PROM_START( ~27'd0    ),
    .SWAB      ( 1         )
) u_dwnld(
    .clk          ( clk            ),
    .ioctl_rom    ( ioctl_rom      ),
    .ioctl_addr   ( { 1'b0, ioctl_addr } ),
    .ioctl_dout   ( ioctl_dout     ),
    .ioctl_wr     ( ioctl_wr       ),
    .gfx4_en      ( 1'b0           ),
    .gfx8_en      ( 1'b0           ),
    .gfx16_en     ( 1'b0           ),
    .gfx16b_en    ( 1'b0           ),
    .gfx16c_en    ( 1'b0           ),
    .prog_addr    ( prog_addr      ),
    .prog_data    ( prog_data      ),
    .prog_mask    ( prog_mask      ),
    .prog_we      ( prog_we        ),
    .prog_rd      ( prog_rd        ),
    .prog_ba      ( prog_ba        ),
    .prom_we      ( prom_we        ),
    .header       ( header         ),
    .sdram_ack    ( prog_ack       )
);

jtframe_headerbyte #(.AW(6)) u_pcbid(
    .clk          ( clk            ),
    .header       ( header         ),
    .ioctl_addr   ( ioctl_addr[5:0]),
    .ioctl_dout   ( ioctl_dout     ),
    .ioctl_wr     ( ioctl_wr       ),
    .dout         ( pcb_id         )
);

// ---------------------------------------------------------------------------
// Bank 0: main CPU
jtframe_rom_1slot #(
    .SDRAMW     ( SDRAMW-1 ),
    .SLOT0_AW   ( 17       ),
    .SLOT0_DW   (  8       )
) u_bank0(
    .rst        ( rst       ),
    .clk        ( clk       ),
    .slot0_addr ( main_addr ),
    .slot0_dout ( main_data ),
    .slot0_cs   ( main_cs   ),
    .slot0_ok   ( main_ok   ),
    .sdram_ack  ( ba_ack[0] ),
    .sdram_rd   ( ba_rd[0]  ),
    .sdram_addr ( ba0_addr  ),
    .data_dst   ( ba_dst[0] ),
    .data_rdy   ( ba_rdy[0] ),
    .data_read  ( data_read )
);

// Bank 1: sound CPU, ADPCM, text tiles
jtframe_rom_3slots #(
    .SDRAMW       ( SDRAMW-1 ),
    .SLOT0_AW     ( 15       ),
    .SLOT0_DW     (  8       ),
    .SLOT1_OFFSET ( PCM_OFFSET  ),
    .SLOT1_AW     ( 15       ),
    .SLOT1_DW     (  8       ),
    .SLOT2_OFFSET ( CHAR_OFFSET ),
    .SLOT2_AW     ( 14       ),
    .SLOT2_DW     ( 32       )
) u_bank1(
    .rst        ( rst       ),
    .clk        ( clk       ),
    .slot0_addr ( snd_addr  ),
    .slot0_dout ( snd_data  ),
    .slot0_cs   ( snd_cs    ),
    .slot0_ok   ( snd_ok    ),
    .slot1_addr ( pcm_addr  ),
    .slot1_dout ( pcm_data  ),
    .slot1_cs   ( pcm_cs    ),
    .slot1_ok   ( pcm_ok    ),
    .slot2_addr ( { char_addr, 1'b0 } ),
    .slot2_dout ( char_data ),
    .slot2_cs   ( char_cs   ),
    .slot2_ok   ( char_ok   ),
    .sdram_ack  ( ba_ack[1] ),
    .sdram_rd   ( ba_rd[1]  ),
    .sdram_addr ( ba1_addr  ),
    .data_dst   ( ba_dst[1] ),
    .data_rdy   ( ba_rdy[1] ),
    .data_read  ( data_read )
);

// Bank 2: fg tiles, sprites
jtframe_rom_2slots #(
    .SDRAMW       ( SDRAMW-1 ),
    .SLOT0_AW     ( 17       ),
    .SLOT0_DW     ( 32       ),
    .SLOT1_OFFSET ( OBJ_OFFSET ),
    .SLOT1_AW     ( 17       ),
    .SLOT1_DW     ( 32       )
) u_bank2(
    .rst        ( rst       ),
    .clk        ( clk       ),
    .slot0_addr ( { fg_addr, 1'b0 } ),
    .slot0_dout ( fg_data   ),
    .slot0_cs   ( fg_cs     ),
    .slot0_ok   ( fg_ok     ),
    .slot1_addr ( { obj_addr, 1'b0 } ),
    .slot1_dout ( obj_data  ),
    .slot1_cs   ( obj_cs    ),
    .slot1_ok   ( obj_ok    ),
    .sdram_ack  ( ba_ack[2] ),
    .sdram_rd   ( ba_rd[2]  ),
    .sdram_addr ( ba2_addr  ),
    .data_dst   ( ba_dst[2] ),
    .data_rdy   ( ba_rdy[2] ),
    .data_read  ( data_read )
);

// Bank 3: bg tiles
jtframe_rom_1slot #(
    .SDRAMW     ( SDRAMW-1 ),
    .SLOT0_AW   ( 17       ),
    .SLOT0_DW   ( 32       )
) u_bank3(
    .rst        ( rst       ),
    .clk        ( clk       ),
    .slot0_addr ( { bg_addr, 1'b0 } ),
    .slot0_dout ( bg_data   ),
    .slot0_cs   ( bg_cs     ),
    .slot0_ok   ( bg_ok     ),
    .sdram_ack  ( ba_ack[3] ),
    .sdram_rd   ( ba_rd[3]  ),
    .sdram_addr ( ba3_addr  ),
    .data_dst   ( ba_dst[3] ),
    .data_rdy   ( ba_rdy[3] ),
    .data_read  ( data_read )
);

assign ba_wr   = 4'd0;
assign ba0_din = 16'd0; assign ba1_din = 16'd0; assign ba2_din = 16'd0; assign ba3_din = 16'd0;
assign ba0_dsn = 2'd3;  assign ba1_dsn = 2'd3;  assign ba2_dsn = 2'd3;  assign ba3_dsn = 2'd3;

endmodule
