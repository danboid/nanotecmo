// Lockstep check of src/t80s_tv80.v (T80s on tv80) against JTFRAME's T80s
// (jtframe/hdl/cpu/t80/T80s.v, the GHDL conversion of the VHDL T80 used in
// the MiSTer core), renamed T80s_ref by sim/run_sims.sh.
// Both CPUs run the same pseudo-random program (HALT removed, DI made EI)
// from the same read-only memory, with a JTFRAME-like clock enable that sometimes skips cycles,
// random WAIT_n, maskable interrupts in all three modes and NMIs. Every bus
// output is compared on every clock; the memory is written by the reference.
`timescale 1ns/1ps
module tb;
`ifndef CYCLES
`define CYCLES 400000
`endif
`ifndef SEED
`define SEED 1
`endif

reg clk = 0, rst_n = 0, cen = 0, wait_n = 1, int_n = 1, nmi_n = 1, busrq_n = 1;
always #10 clk = ~clk;

wire [15:0] a0, a1;
wire [ 7:0] d0, d1;
wire m1_0, mreq_0, iorq_0, rd_0, wr_0, rfsh_0, halt_0, busak_0;
wire m1_1, mreq_1, iorq_1, rd_1, wr_1, rfsh_1, halt_1, busak_1;
reg  [ 7:0] din;
reg  [ 7:0] mem[0:65535];
integer iecnt=0, ilcnt=0;
integer i, cycles = 0, errors = 0, nmis = 0, ints = 0, m1s = 0, waits = 0;

T80s_ref u_ref(
    .RESET_n( rst_n ), .CLK( clk ), .CEN( cen ), .WAIT_n( wait_n ), .INT_n( int_n ),
    .NMI_n( nmi_n ), .BUSRQ_n( busrq_n ), .M1_n( m1_0 ), .MREQ_n( mreq_0 ), .IORQ_n( iorq_0 ),
    .RD_n( rd_0 ), .WR_n( wr_0 ), .RFSH_n( rfsh_0 ), .HALT_n( halt_0 ), .BUSAK_n( busak_0 ),
    .OUT0( 1'b0 ), .A( a0 ), .DI( din ), .DOUT( d0 ) );

T80s u_dut(
    .RESET_n( rst_n ), .CLK( clk ), .CEN( cen ), .WAIT_n( wait_n ), .INT_n( int_n ),
    .NMI_n( nmi_n ), .BUSRQ_n( busrq_n ), .M1_n( m1_1 ), .MREQ_n( mreq_1 ), .IORQ_n( iorq_1 ),
    .RD_n( rd_1 ), .WR_n( wr_1 ), .RFSH_n( rfsh_1 ), .HALT_n( halt_1 ), .BUSAK_n( busak_1 ),
    .OUT0( 1'b0 ), .A( a1 ), .DI( din ), .DOUT( d1 ) );

// data bus: memory, I/O (a function of the port address) or the interrupt vector
always @(*) begin
    if( !iorq_0 && !m1_0 ) din = 8'hff;                 // RST 38 (IM 0) / IM 2 vector low
    else if( !iorq_0 ) din = a0[7:0] ^ 8'h5a;
    else din = mem[a0];
end

reg [7:0] tmp;
// xorshift32: the same sequence in every simulator (Verilator's seeded
// $random has poor low bits)
reg [31:0] rs = 32'h1234_5678 ^ `SEED;
function [31:0] rnd(input dummy);
    begin
        rs = rs ^ (rs << 13);
        rs = rs ^ (rs >> 17);
        rs = rs ^ (rs << 5);
        rnd = rs;
    end
endfunction
initial begin
    for( i=0; i<65536; i=i+1 ) begin
        tmp = rnd(0) >> 11;
        if( tmp == 8'h76 ) tmp = 8'h00;                  // no HALT
        if( tmp == 8'hf3 ) tmp = 8'hfb;                  // no DI, so interrupts happen
        mem[i] = tmp;
    end
`ifndef UNDOC
    // documented instructions only: DD/FD CB d op must use (IX+d)/(IY+d),
    // i.e. op[2:0]=6 (the undocumented forms that also copy the result to
    // a register are not in tv80, which is based on an older T80)
    for( i=0; i<65532; i=i+1 )
        if( (mem[i]==8'hdd || mem[i]==8'hfd) && mem[i+1]==8'hcb ) mem[i+3][2:0] = 3'd6;
`endif
    // IM 2 table and the RST/NMI entry points: plain code like the rest
    repeat(8) @(posedge clk);
    rst_n = 1;
end

reg [1:0] cnt = 0;
reg       iack_l = 0;
always @(posedge clk) begin
    // clock enable every 4 clocks, with some lost (as jtframe_gated_cen when
    // the ROM is busy) and the rest pulled in
    cnt <= cnt + 1'd1;
    cen <= cnt == 0 ? (rnd(0) % 8 != 0) : (rnd(0) % 64 == 0);
    if( cen ) begin
        wait_n <= (rnd(0) % 6) != 0;
        if( rnd(0) % 400 == 0 ) int_n <= 0;
        if( !m1_0 && !iorq_0 ) int_n <= 1;
        nmi_n <= (rnd(0) % 3000) != 0;
        if( !nmi_n ) nmis = nmis + 1;
        if( !wait_n ) waits = waits+1;
    end
    if( rst_n ) begin
        cycles = cycles + 1;
        // memory is read-only: writes would soon turn the random program
        // into NOPs. Written data are still compared.
        if( !m1_0 && !mreq_0 && !rd_0 && cen ) m1s = m1s+1;
        iack_l <= !m1_0 && !iorq_0;
`ifdef TRACE
        if( !m1_0 && !mreq_0 && !rd_0 && cen && cycles > `TRACE-600 && cycles < `TRACE ) $display("M1 %h %h F=%h A=%h IFF2=%b", a0, din, u_dut.u_core.F, u_dut.u_core.ACC, u_dut.u_core.IntE_FF2);
`endif
`ifdef DBGINT
        if( cen && u_dut.u_core.IntE_FF1 ) iecnt = iecnt + 1;
        if( cen && !int_n ) ilcnt = ilcnt + 1;
`endif
        if( !m1_0 && !iorq_0 && !iack_l ) ints = ints+1;
        if( { a0, m1_0, mreq_0, iorq_0, rd_0, wr_0, rfsh_0, halt_0, busak_0 } !==
            { a1, m1_1, mreq_1, iorq_1, rd_1, wr_1, rfsh_1, halt_1, busak_1 } ||
            ( !wr_0 && d0 !== d1 ) ) begin
            errors = errors + 1;
            if( errors < 10 )
                $display("cycle %0d: ref A=%h M1=%b MREQ=%b IORQ=%b RD=%b WR=%b RFSH=%b HALT=%b D=%h | tv80 A=%h M1=%b MREQ=%b IORQ=%b RD=%b WR=%b RFSH=%b HALT=%b D=%h",
                    cycles, a0, m1_0, mreq_0, iorq_0, rd_0, wr_0, rfsh_0, halt_0, d0,
                            a1, m1_1, mreq_1, iorq_1, rd_1, wr_1, rfsh_1, halt_1, d1);
        end
`ifdef TRACE
        if( cen && cycles > `TRACE-80 && cycles < `TRACE+10 )
            $display("%0d w=%b int=%b nmi=%b | ref A=%h M1%b MQ%b IO%b RD%b WR%b RF%b mc=%0d ts=%0d | tv A=%h M1%b MQ%b IO%b RD%b WR%b RF%b mc=%b ts=%b din=%h IR=%h d=%h/%h",
                cycles, wait_n, int_n, nmi_n, a0, m1_0, mreq_0, iorq_0, rd_0, wr_0, rfsh_0, u_ref.mcycle, u_ref.tstate,
                a1, m1_1, mreq_1, iorq_1, rd_1, wr_1, rfsh_1, u_dut.mcycle, u_dut.tstate, din, u_dut.u_core.IR, d0, d1);
`endif
        if( cycles == `CYCLES ) begin
`ifdef DBGINT
            $display("IntE_FF1 high %0d cen, int_n low %0d cen", iecnt, ilcnt);
`endif
            $display("Z80 lockstep seed %0d: %0d clocks, %0d instructions, %0d interrupts, %0d NMI clocks, %0d wait states: %0d mismatches %s",
                `SEED, cycles, m1s, ints, nmis, waits, errors, errors==0 ? "PASS" : "FAIL");
            $finish;
        end
    end
end
endmodule
