// NanoTecmo: sound board of Rygar / Silkworm / Gemini Wing (MAME tecmo.cpp)
//
// Z80 at 4 MHz, YM3526 (Rygar) or YM3812 at 4 MHz, MSM5205 ADPCM with a
// sample address counter. The YM3812 core (jtopl2) also plays Rygar's
// YM3526 music: the YM3812 only adds waveform selection, which is off until
// the program enables it, and Rygar's program doesn't.
//
// Memory maps (MAME):
//   Rygar:  0000-3fff ROM, 4000-47ff RAM, 8000-8001 YM3526,
//           c000 latch (r) / ADPCM start (w), d000 ADPCM end, e000 volume,
//           f000 latch acknowledge
//   others: 0000-7fff ROM, 8000-87ff RAM, a000-a001 YM3812,
//           c000 latch (r) / ADPCM start (w), c400 end, c800 volume,
//           cc00 latch acknowledge
//   Back Fire bootleg: no MSM5205, extra RAM at 2000-207f
// The main CPU's sound latch drives NMI until it is acknowledged.

module tecmo_sound(
    input             rst,
    input             clk,
    input             cen4,         // 4 MHz, gated by the ROM wait
    input             opl_cen,      // 4 MHz
    input             adpcm_cen,    // 400 kHz (Rygar) / 384 kHz
    input             rygar,
    input             no_adpcm,     // Back Fire bootleg

    input             latch_wr,
    input       [7:0] latch_din,

    output     [14:0] rom_addr,
    output            rom_cs,
    input             rom_ok,
    input       [7:0] rom_data,

    output     [14:0] pcm_addr,
    output            pcm_cs,
    input             pcm_ok,
    input       [7:0] pcm_data,

    output reg signed [15:0] snd
);

wire [15:0] A;
wire  [7:0] cpu_dout;
reg   [7:0] cpu_din;
wire        mreq_n, rd_n, wr_n, rfsh_n, iorq_n, m1_n;
wire        opl_irq_n;
reg         nmi_n = 1;
reg   [7:0] latch;

wire mem = !mreq_n && rfsh_n;
wire wr  = mem && !wr_n;

// ---- address decoding
reg scr_cs, ram_cs, opl_cs, lat_cs, astart_cs, aend_cs, vol_cs, ack_cs, rom_area;
always @(*) begin
    scr_cs = 0; ram_cs = 0; opl_cs = 0; lat_cs = 0;
    astart_cs = 0; aend_cs = 0; vol_cs = 0; ack_cs = 0; rom_area = 0;
    if( rygar ) begin
        rom_area  = A[15:14] == 2'b00;
        ram_cs    = A[15:11] == 5'b0100_0;
        opl_cs    = A[15:1]  == 15'h4000;          // 8000-8001
        lat_cs    = A == 16'hc000;
        astart_cs = A == 16'hc000;
        aend_cs   = A == 16'hd000;
        vol_cs    = A == 16'he000;
        ack_cs    = A == 16'hf000;
    end else begin
        scr_cs    = no_adpcm && A[15:7] == 9'h040;  // 2000-207f
        rom_area  = !A[15] && !scr_cs;
        ram_cs    = A[15:11] == 5'b1000_0;
        opl_cs    = A[15:1]  == 15'h5000;          // a000-a001
        lat_cs    = A == 16'hc000;
        astart_cs = A == 16'hc000 && !no_adpcm;
        aend_cs   = A == 16'hc400 && !no_adpcm;
        vol_cs    = A == 16'hc800 && !no_adpcm;
        ack_cs    = A == 16'hcc00;
    end
end

assign rom_cs   = mem && rom_area;
assign rom_addr = rygar ? { 1'b0, A[13:0] } : A[14:0];

// ---- RAM
wire [7:0] ram_q, scr_q;
tecmo_spram #(.AW(11)) u_ram( .clk(clk), .addr(A[10:0]), .din(cpu_dout), .we(wr & ram_cs), .dout(ram_q) );
tecmo_spram #(.AW(7))  u_scr( .clk(clk), .addr(A[6:0]),  .din(cpu_dout), .we(wr & scr_cs), .dout(scr_q) );

always @(*) begin
    cpu_din = 8'hff;
    if( rom_cs ) cpu_din = rom_data;
    if( ram_cs ) cpu_din = ram_q;
    if( scr_cs ) cpu_din = scr_q;
    if( lat_cs ) cpu_din = latch;
end

// ---- sound latch: NMI while data is pending
always @(posedge clk) begin
    if( rst ) begin
        nmi_n <= 1;
        latch <= 0;
    end else begin
        if( latch_wr ) begin
            latch <= latch_din;
            nmi_n <= 0;
        end
        if( wr && ack_cs ) nmi_n <= 1;
    end
end

T80s #(.Mode(0), .T2Write(1), .IOWait(1)) u_cpu(
    .RESET_n    ( ~rst      ),
    .CLK        ( clk       ),
    .CEN        ( cen4      ),
    .WAIT_n     ( 1'b1      ),
    .INT_n      ( opl_irq_n ),
    .NMI_n      ( nmi_n     ),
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

// ---- FM
wire signed [15:0] fm;
reg  wr_l;
always @(posedge clk) wr_l <= wr;

jtopl2 u_opl(
    .rst    ( rst       ),
    .clk    ( clk       ),
    .cen    ( opl_cen   ),
    .din    ( cpu_dout  ),
    .addr   ( A[0]      ),
    .cs_n   ( ~opl_cs   ),
    .wr_n   ( ~(wr & ~wr_l) ),     // one write strobe per CPU write
    .dout   (           ),
    .irq_n  ( opl_irq_n ),
    .snd    ( fm        ),
    .sample (           )
);

// ---- ADPCM (MAME adpcm_int): the address counter runs from start<<8; on
// each VCK the high, then the low nibble of the byte is played; it stops
// when the low byte of the counter wraps with the high byte equal to end.
reg  [15:0] apos;
reg   [7:0] aend;
reg   [3:0] avol;
reg         aon = 0, atog = 0;
reg   [3:0] anib;
wire        vck;
wire signed [11:0] pcm;
reg         vck_l;

assign pcm_addr = apos[14:0];
assign pcm_cs   = aon;

always @(posedge clk) begin
    if( rst ) begin
        aon  <= 0;
        atog <= 0;
        aend <= 0;
        avol <= 0;
        apos <= 0;
        anib <= 0;
    end else begin
        vck_l <= vck;
        if( wr && astart_cs ) begin
            apos <= { cpu_dout, 8'd0 };
            atog <= 0;
            aon  <= 1;
        end
        if( wr && aend_cs ) aend <= cpu_dout;
        if( wr && vol_cs  ) avol <= cpu_dout[3:0];
        if( vck && !vck_l && aon ) begin
            if( atog ) begin
                anib <= pcm_data[3:0];
                apos <= apos + 16'd1;
                if( apos[7:0] == 8'hff && apos[15:8] == aend ) aon <= 0;
            end else begin
                anib <= pcm_data[7:4];
            end
            atog <= ~atog;
        end
    end
end

jt5205 #(.INTERPOL(0)) u_adpcm(
    .rst    ( rst | ~aon ),
    .clk    ( clk       ),
    .cen    ( adpcm_cen ),
    .sel    ( 2'd2      ),      // S48: 8.3 kHz (Rygar) / 8 kHz
    .din    ( anib      ),
    .sound  ( pcm       ),
    .sample (           ),
    .irq    ( vck       ),
    .vclk_o (           )
);

// ---- mixer
// MAME: Rygar YM3526 1.0, MSM5205 0.5; the others YM3812 0.33, MSM 0.5.
// The MSM5205 volume register scales the ADPCM by vol/15.
// Here: Rygar   fm/2 + pcm*vol/64     (pcm = 16-bit ADPCM)
//       others  fm/2 + pcm*vol*3/64
wire signed [15:0] pcm16 = { pcm, 4'd0 };
wire signed [20:0] pcmv  = pcm16 * $signed({ 1'b0, avol });       // x vol (0-15)
wire signed [22:0] pcmx  = rygar ? { {2{pcmv[20]}}, pcmv } :
                                   { {2{pcmv[20]}}, pcmv } + { pcmv[20], pcmv, 1'b0 };  // x1 or x3
wire signed [17:0] mix   = { {3{fm[15]}}, fm[15:1] } + { {2{pcmx[22]}}, pcmx[21:6] };  // fm/2 + pcmx/64

always @(posedge clk) begin
    if( rst ) snd <= 0;
    else if( mix[17:15] != {3{mix[17]}} ) snd <= mix[17] ? 16'sh8000 : 16'sh7fff;
    else snd <= mix[15:0];
end

endmodule
