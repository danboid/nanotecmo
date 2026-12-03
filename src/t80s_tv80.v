// NanoTrojan: a T80s replacement built on Guy Hutchison's tv80 core
// (src/tv80, the Verilog translation of Daniel Wallner's T80).
//
// jtframe_z80 instantiates T80s. In synthesis JTFRAME uses the VHDL T80, and
// for Yosys a GHDL conversion of it (jtframe/hdl/cpu/t80/T80s.v), which
// synthesises to about 15% more LUTs than tv80. Jotego's own simulations use
// tv80s in its place. This module has T80s's ports and reproduces
// jtframe's T80s.vhd bus process (RD_n/WR_n/MREQ_n/IORQ_n generation with
// the CEN clock enable, refresh MREQ_n in T3 of M1, DI_Reg latch), around
// tv80_core. OUT0 (OUT (C),0 vs OUT (C),255) isn't supported by tv80: it
// always outputs 0, the Z80 behaviour, which is what OUT0=0 selects.
module T80s #(parameter
    Mode    = 0,    // 0 => Z80
    T2Write = 1,    // 0 => WR_n active in T3, /=0 => WR_n active in T2
    IOWait  = 1     // 0 => Single cycle I/O, 1 => Std I/O cycle
)(
    input         RESET_n,
    input         CLK,
    input         CEN,
    input         WAIT_n,
    input         INT_n,
    input         NMI_n,
    input         BUSRQ_n,
    output        M1_n,
    output reg    MREQ_n,
    output reg    IORQ_n,
    output reg    RD_n,
    output reg    WR_n,
    output        RFSH_n,
    output        HALT_n,
    output        BUSAK_n,
    input         OUT0,
    output [15:0] A,
    input  [ 7:0] DI,
    output [ 7:0] DOUT
);

wire       intcycle_n, no_read, write, iorq;
wire [6:0] mcycle, tstate;     // one-hot in tv80
reg  [7:0] di_reg;

// STA_ONLY: for a timing-analysis-only build (see README, "Timing"): the
// reset is tied off so that nextpnr's report isn't dominated by the
// falling-edge reset -> asynchronous clear paths. Never for a real bitstream.
`ifdef STA_ONLY
wire rst_n_core = 1'b1;
`else
wire rst_n_core = RESET_n;
`endif

tv80_core #(.Mode(Mode), .IOWait(IOWait)) u_core(
    .reset_n    ( rst_n_core),
    .clk        ( CLK       ),
    .cen        ( CEN       ),
    .wait_n     ( WAIT_n    ),
    .int_n      ( INT_n     ),
    .nmi_n      ( NMI_n     ),
    .busrq_n    ( BUSRQ_n   ),
    .m1_n       ( M1_n      ),
    .iorq       ( iorq      ),
    .no_read    ( no_read   ),
    .write      ( write     ),
    .rfsh_n     ( RFSH_n    ),
    .halt_n     ( HALT_n    ),
    .busak_n    ( BUSAK_n   ),
    .A          ( A         ),
    .dinst      ( DI        ),
    .di         ( di_reg    ),
    .dout       ( DOUT      ),
    .mc         ( mcycle    ),
    .ts         ( tstate    ),
    .intcycle_n ( intcycle_n),
    .IntE       (           ),
    .stop       (           )
);

always @(posedge CLK or negedge rst_n_core) begin
    if( !rst_n_core ) begin
        RD_n   <= 1;
        WR_n   <= 1;
        IORQ_n <= 1;
        MREQ_n <= 1;
        di_reg <= 0;
    end else if( CEN ) begin
        RD_n   <= 1;
        WR_n   <= 1;
        IORQ_n <= 1;
        MREQ_n <= 1;
        if( mcycle[0] ) begin
            if( tstate[1] || (tstate[2] && !WAIT_n) ) begin
                RD_n   <= ~intcycle_n;
                MREQ_n <= ~intcycle_n;
                IORQ_n <=  intcycle_n;
            end
            if( tstate[3] ) MREQ_n <= 0;    // refresh
        end else begin
            if( (tstate[1] || (tstate[2] && !WAIT_n)) && !no_read && !write ) begin
                RD_n   <= 0;
                IORQ_n <= ~iorq;
                MREQ_n <=  iorq;
            end
            if( T2Write == 0 ) begin
                if( tstate[2] && write ) begin
                    WR_n   <= 0;
                    IORQ_n <= ~iorq;
                    MREQ_n <=  iorq;
                end
            end else begin
                if( (tstate[1] || (tstate[2] && !WAIT_n)) && write ) begin
                    WR_n   <= 0;
                    IORQ_n <= ~iorq;
                    MREQ_n <=  iorq;
                end
            end
        end
        if( tstate[2] && WAIT_n ) di_reg <= DI;
    end
end

endmodule
