// Streams a ROM image from the Tang Nano 20K's SPI flash into JTFRAME's
// ioctl download port. Uses the plain READ (0x03) command, SPI mode 0,
// SCK = clk/4 (12 MHz at 48 MHz). One byte comes out every 32 clock cycles,
// which leaves JTFRAME's download logic plenty of time to write each byte to
// SDRAM.
//
// Each image in flash starts with a 16-byte header written by mkflash.py:
//   bytes 0-3  "JTKN"
//   bytes 4-7  image length in bytes (big endian), excluding this header
//   bytes 8-9  DIP switches (little endian, as JTFRAME's dipsw[15:0])
//   byte  10   sound volume (JTFRAME snd_vol)
//   bytes 11-15 reserved
// The .rom file produced by "jtframe mra2rom" follows the header.

module flash_loader(
    input             rst,
    input             clk,

    input             start,        // pulse
    input      [23:0] base,         // flash byte address of the image header
    input             probe,        // only check the header (error = no game)
    output reg        busy,
    output reg        done,         // pulse when finished
    output reg        error,        // header missing or bad length

    output reg [15:0] dipsw,
    output reg  [7:0] snd_vol,

    output reg [25:0] ioctl_addr,     // driven from addr (21 bits)
    output reg  [7:0] ioctl_dout,
    output reg        ioctl_wr,
    output reg        ioctl_rom,    // high while the image body is streamed

    output reg        flash_cs_n,
    output reg        flash_clk,
    output reg        flash_mosi,
    input             flash_miso
);

localparam [31:0] MAGIC = "JTKN";
localparam [23:0] MAXLEN = 24'h200000;  // 2 MB (Trojan's image is 0xC8010 bytes)

reg  [ 1:0] div;
reg  [ 5:0] bitcnt;
reg  [31:0] shout;
reg  [ 7:0] shin;
reg  [23:0] left;       // header: image length; then bytes left
reg  [ 3:0] hcnt;       // header byte counter
reg         bad;        // header magic or length wrong
reg  [20:0] addr;       // 2 MB at most
reg  [ 2:0] st;

always @(*) ioctl_addr = { 5'd0, addr };

localparam IDLE=3'd0, CMD=3'd1, HEAD=3'd2, CHECK=3'd3, DATA=3'd4, FINISH=3'd5;

wire [7:0] byte_in = { shin[6:0], flash_miso };

always @(posedge clk) begin
    if( rst ) begin
        st         <= IDLE;
        busy       <= 0;
        done       <= 0;
        error      <= 0;
        flash_cs_n <= 1;
        flash_clk  <= 0;
        flash_mosi <= 0;
        ioctl_wr   <= 0;
        ioctl_rom  <= 0;
        addr       <= 0;
        ioctl_dout <= 0;
        div        <= 0;
        dipsw      <= 16'hffff;
        snd_vol    <= 8'h80;
    end else begin
        done     <= 0;
        ioctl_wr <= 0;
        case( st )
            IDLE: if( start ) begin
                busy       <= 1;
                error      <= 0;
                flash_cs_n <= 0;
                shout      <= { 8'h03, base };
                bitcnt     <= 6'd32;
                hcnt       <= 0;
                bad        <= 0;
                addr       <= 21'h1fffff;   // incremented before the first write
                div        <= 0;
                st         <= CMD;
            end
            CMD, HEAD, DATA: begin
                div <= div + 2'd1;
                case( div )
                    2'd0: if( st==CMD ) flash_mosi <= shout[31];   // change data while SCK is low
                    2'd1: begin                                    // rising edge: sample
                        flash_clk <= 1;
                        shin      <= byte_in;
                    end
                    2'd3: begin                                    // falling edge
                        flash_clk <= 0;
                        shout     <= { shout[30:0], 1'b0 };
                        bitcnt    <= bitcnt - 6'd1;
                        if( bitcnt==6'd1 ) begin
                            bitcnt <= 6'd8;
                            case( st )
                                CMD:  st <= HEAD;
                                HEAD: begin
                                    hcnt <= hcnt + 4'd1;
                                    case( hcnt )
                                        4'd0: if( shin != MAGIC[31:24] ) bad <= 1;
                                        4'd1: if( shin != MAGIC[23:16] ) bad <= 1;
                                        4'd2: if( shin != MAGIC[15: 8] ) bad <= 1;
                                        4'd3: if( shin != MAGIC[ 7: 0] ) bad <= 1;
                                        4'd4: if( shin != 8'd0 ) bad <= 1;      // length < 16 MB
                                        4'd5,4'd6,4'd7: left <= { left[15:0], shin };
                                        4'd8:  dipsw[ 7:0] <= shin;
                                        4'd9:  dipsw[15:8] <= shin;
                                        4'd10: snd_vol     <= shin;
                                        default:;
                                    endcase
                                    if( hcnt==4'd15 ) st <= CHECK;
                                end
                                default: begin // DATA
                                    ioctl_dout <= shin;
                                    addr       <= addr + 21'd1;
                                    ioctl_wr   <= 1;
                                    left       <= left - 24'd1;
                                    if( left==24'd1 ) st <= FINISH;
                                end
                            endcase
                        end
                    end
                    default:;
                endcase
            end
            CHECK: begin
                // the SPI clock is held low here; the flash keeps its position
                if( bad || left == 0 || left > MAXLEN ) begin
                    error <= 1;
                    st    <= FINISH;
                end else if( probe ) begin
                    st    <= FINISH;
                end else begin
                    ioctl_rom <= 1;
                    div       <= 0;
                    st        <= DATA;
                end
            end
            FINISH: begin
                flash_cs_n <= 1;
                flash_mosi <= 0;
                ioctl_rom  <= 0;
                busy       <= 0;
                done       <= 1;
                st         <= IDLE;
            end
            default: st <= IDLE;
        endcase
    end
end

endmodule
