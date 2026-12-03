// NanoTecmo: block RAM building blocks (inferred; Yosys maps them to the
// GW2AR-18's BSRAM, Verilator/Icarus simulate them directly).

// Port A: read/write (CPU). Port B: read only (video). Same clock.
// Both outputs are registered (one clock of read latency).
module tecmo_dpram #(parameter AW=10, DW=8)(
    input               clk,
    input      [AW-1:0] a_addr,
    input      [DW-1:0] a_din,
    input               a_we,
    output reg [DW-1:0] a_dout,
    input      [AW-1:0] b_addr,
    output reg [DW-1:0] b_dout
);
reg [DW-1:0] mem[0:(1<<AW)-1];
`ifdef SIMULATION
integer i;
initial for( i=0; i<(1<<AW); i=i+1 ) mem[i] = 0;
`endif
always @(posedge clk) begin
    if( a_we ) mem[a_addr] <= a_din;
    a_dout <= mem[a_addr];
end
always @(posedge clk) b_dout <= mem[b_addr];
endmodule

// Single port RAM (CPU work RAM), registered output
module tecmo_spram #(parameter AW=12, DW=8)(
    input               clk,
    input      [AW-1:0] addr,
    input      [DW-1:0] din,
    input               we,
    output reg [DW-1:0] dout
);
reg [DW-1:0] mem[0:(1<<AW)-1];
`ifdef SIMULATION
integer i;
initial for( i=0; i<(1<<AW); i=i+1 ) mem[i] = 0;
`endif
always @(posedge clk) begin
    if( we ) mem[addr] <= din;
    dout <= mem[addr];
end
endmodule

// Simple dual port: write port A, read port B (line buffers)
module tecmo_sdpram #(parameter AW=9, DW=10)(
    input               clk,
    input      [AW-1:0] wr_addr,
    input      [DW-1:0] din,
    input               we,
    input      [AW-1:0] rd_addr,
    output reg [DW-1:0] dout
);
reg [DW-1:0] mem[0:(1<<AW)-1];
`ifdef SIMULATION
integer i;
initial for( i=0; i<(1<<AW); i=i+1 ) mem[i] = 0;
`endif
always @(posedge clk) if( we ) mem[wr_addr] <= din;
always @(posedge clk) dout <= mem[rd_addr];
endmodule
