// NanoTecmo: CPU clock enable with SDRAM wait gating and cycle recovery.
//
// A tick is generated every DIV clocks (runtime value, so one bitstream can
// run the main Z80 at 6 MHz for Rygar and 8 MHz for the later games). While
// busy (the CPU waits for ROM data from the SDRAM) the ticks are owed, and
// paid back as soon as busy is low, one every other clock, up to MAXOWED of
// them, so the CPU keeps its average speed as JTFRAME's gated cen does.
// cen is combinational in busy: it is never high while busy is.
module tecmo_cen #(parameter W=4, MAXOWED=4)(
    input          clk,
    input          rst,
    input  [W-1:0] div,     // clocks per tick
    input          busy,
    output         cen
);

reg [W-1:0] cnt   = 0;
reg   [2:0] owed  = 0;
reg         gap   = 0;      // a cen was given last clock

wire tick = cnt >= div - 1'd1;
assign cen = owed != 0 && !gap && !busy;

always @(posedge clk) begin
    if( rst ) begin
        cnt  <= 0;
        owed <= 0;
        gap  <= 0;
    end else begin
        cnt <= tick ? {W{1'b0}} : cnt + 1'd1;
        gap <= cen;
        case( {tick, cen} )
            2'b10: if( owed != MAXOWED[2:0] ) owed <= owed + 3'd1;
            2'b01: owed <= owed - 3'd1;
            default:;
        endcase
    end
end

endmodule
