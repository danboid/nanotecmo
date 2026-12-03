// I2S output for the Tang Nano 20K's on-board MAX98357A amplifier
// (pins from Sipeed's TangNano-20K-example/audio: PA_EN 51, HP_DIN 54,
// HP_WS 55, HP_BCK 56).
// 48 MHz / 32 = 1.5 MHz bit clock, 32 bits per frame -> 46.875 kHz,
// 16-bit samples, same sample on both channels. Standard I2S framing: WS
// changes one bit clock before the MSB; data changes on the falling edge.
module tang_i2s(
    input                clk,      // 48 MHz
    input  signed [15:0] snd,
    output               bck,
    output reg           ws,
    output reg           din,
    output               pa_en
);

reg  [ 9:0] cnt = 0;
reg  [31:0] frame = 0;
wire [ 4:0] slot = cnt[9:5];
wire [ 4:0] bit_ix = 5'd31 - (slot - 5'd1);

assign bck   = cnt[4];
assign pa_en = 1'b1;

always @(posedge clk) begin
    cnt <= cnt + 10'd1;
    if( cnt[4:0] == 5'd0 ) begin           // falling edge of bck
        ws <= slot[4];
        if( slot == 5'd1 ) begin
            frame <= { snd, snd };
            din   <= snd[15];
        end else begin
            din   <= frame[bit_ix];
        end
    end
end

endmodule
