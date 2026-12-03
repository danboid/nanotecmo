`timescale 1ns/1ps
// SDRAM phase calibration test: tang_sdram + sdram_cal + an SDRAM model with
// board delays. The SDRAM clock is the 48 MHz clock delayed by phase*T/16.
//   DCLK  : FPGA clock -> SDRAM clock pin delay
//   DOMIN/DOMAX : command/address/data output delay range (signals are X
//                 in between, widened by tIH/tIS)
//   DIN   : SDRAM data -> FPGA input delay
module tb;
parameter real T     = 20.8333;
parameter real DCLK  = `DCLK;
parameter real DOMIN = `DOMIN;
parameter real DOMAX = `DOMAX;
parameter real DIN   = `DIN;
localparam real TIS = 1.5, TIH = 0.8;

reg clk = 0;
always #(T/2) clk = ~clk;

wire [3:0] setting;
wire [3:0] phase = setting;
reg clk_sd = 0;
always @(clk) clk_sd <= #(phase*T/16.0 + DCLK) clk;

reg rst = 1;
initial begin repeat(20) @(posedge clk); rst <= 0; end

wire        sdram_rst, sdram_init, busy;
wire [21:0] prog_addr; wire [15:0] prog_data, dout; wire [1:0] prog_ba;
wire        prog_we, prog_rd, prog_ack, prog_dst, prog_rdy, prog_dok;
wire [15:0] good; wire sweeping;
reg         sweep = 0;

sdram_cal #(.WORDS_LOG2(`WL2)) u_cal(
    .rst(rst), .clk(clk), .sweep(sweep), .step_up(1'b0), .step_dn(1'b0),
    .busy(busy), .setting(setting), .good(good), .sweeping(sweeping),
    .sdram_rst(sdram_rst), .sdram_init(sdram_init),
    .prog_addr(prog_addr), .prog_data(prog_data), .prog_ba(prog_ba),
    .prog_we(prog_we), .prog_rd(prog_rd), .prog_ack(prog_ack), .prog_dst(prog_dst),
    .dout(dout));

wire [31:0] fdq; wire [10:0] sa; wire [1:0] sba; wire [3:0] dqm; wire nwe,ncas,nras,ncs,cke;
tang_sdram u_sdram(
    .rst(sdram_rst), .clk(clk), .init(sdram_init), .prog_en(1'b1), .dq_neg(1'b1),
    .ba0_addr(22'd0), .ba1_addr(22'd0), .ba2_addr(22'd0), .ba3_addr(22'd0),
    .ba_rd(4'd0), .ba_wr(4'd0), .ba0_din(16'd0), .ba1_din(16'd0), .ba2_din(16'd0), .ba3_din(16'd0),
    .ba0_dsn(2'b11), .ba1_dsn(2'b11), .ba2_dsn(2'b11), .ba3_dsn(2'b11),
    .ba_ack(), .ba_rdy(), .ba_dst(), .ba_dok(), .dout(dout),
    .prog_addr(prog_addr), .prog_data(prog_data), .prog_dsn(2'b00), .prog_ba(prog_ba),
    .prog_we(prog_we), .prog_rd(prog_rd), .prog_dok(prog_dok), .prog_rdy(prog_rdy), .prog_dst(prog_dst), .prog_ack(prog_ack),
    .IO_sdram_dq(fdq), .O_sdram_addr(sa), .O_sdram_ba(sba), .O_sdram_dqm(dqm),
    .O_sdram_wen_n(nwe), .O_sdram_cas_n(ncas), .O_sdram_ras_n(nras), .O_sdram_cs_n(ncs), .O_sdram_cke(cke));

// FPGA outputs as seen at the SDRAM: X while they may be changing
wire [15:0] fpga_dq_drv = u_sdram.u_sdram.u_sdram.dq_pad;
wire [37:0] o_now = { fpga_dq_drv, sa, sba, dqm, nwe, ncas, nras, ncs, cke };
reg  [37:0] o_d;
always @(o_now) begin
    o_d <= #(DOMIN-TIH) {38{1'bx}};
    o_d <= #(DOMAX+TIS) o_now;
end
wire [15:0] m_dq_in = o_d[37:22];
wire [31:0] m_dq_out; wire m_dq_oe;

cal_sdram_model u_model(.clk(clk_sd), .cke(o_d[0]), .cs_n(o_d[1]), .ras_n(o_d[2]), .cas_n(o_d[3]),
    .we_n(o_d[4]), .addr(o_d[21:11]), .ba(o_d[10:9]), .dqm(o_d[8:5]),
    .dq({16'hffff, m_dq_in}), .dq_out(m_dq_out), .dq_oe(m_dq_oe));

// SDRAM data back to the FPGA
reg [15:0] back;
always @(m_dq_oe or m_dq_out) back <= #(DIN) m_dq_oe ? m_dq_out[15:0] : 16'hzzzz;
assign fdq[15:0] = back;

initial begin
    wait(!rst);
    repeat(10) @(posedge clk);
    sweep <= 1; @(posedge clk); sweep <= 0;
    repeat(10) @(posedge clk);
    wait(!busy);
    begin : pr
        integer i; reg [8*16-1:0] m;
        m = "";
        for(i=0;i<16;i=i+1) m = { m, good[i] ? "+" : "." };
        $display("DCLK=%0.1f DO=%0.1f..%0.1f DIN=%0.1f  phases 0-15: %s  chosen phase=%0d good=%b",
            DCLK, DOMIN, DOMAX, DIN, m, setting, good[setting]);
    end
    $finish;
end
endmodule
