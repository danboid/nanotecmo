`timescale 1ns/1ps
module tb;
reg clk=0; always #10.4167 clk=~clk;
reg signed [15:0] snd = 16'h1234;
wire bck, ws, din, en;
tang_i2s u(.clk(clk),.snd(snd),.bck(bck),.ws(ws),.din(din),.pa_en(en));
// receiver: per the I2S spec the MSB is sampled on the 2nd rising bck after a WS change
reg wsr=0; integer cnt=0, frames=0, errs=0; reg [15:0] w=0, exp_v=16'h1234; reg side=0;
always @(posedge bck) begin
    w = {w[14:0], din};                         // shift every bit
    if( ws != wsr ) begin                       // this bit is the LSB of the word for the old WS side
        frames = frames + (wsr==0);
        if( frames>3 && w!==exp_v ) begin errs=errs+1; if(errs<4) $display("%s word %h expected %h", wsr?"R":"L", w, exp_v); end
    end
    wsr = ws;
end
initial begin
    #2000000; snd = -16'sd12345; #100000 exp_v = -16'sd12345; #2000000;
    $display("left words=%0d errors=%0d, fs=%0.1f kHz", frames, errs, frames/4.1);
    $finish;
end
endmodule
