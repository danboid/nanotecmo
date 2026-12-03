// SDRAM timing calibration for the Tang Nano 20K
//
// The SDRAM clock pin is driven by a PLL output whose phase can be changed
// at run time in 16 steps of 22.5 degrees (rPLL with DYN_DA_EN). The
// controller samples read data on the falling clock edge (jtframe_sdram64
// patch, dq_neg=1), which gives the widest window in simulation for any
// board delay from 0 to about 15 ns. The board delays from the FPGA to the
// embedded SDRAM and back are not known well enough to pick a fixed phase,
// so at power up all 16 phases are tried:
//
//   for each setting: reset and initialise the SDRAM controller, write a
//   block of pseudo-random words to all four banks through JTFRAME's
//   programming port, read them back and compare.
//
// The middle of the longest run of good phases is then used. The menu shows the results, and the user can step through the
// settings by hand (each step re-tests that setting).

module sdram_cal #(
    parameter      WORDS_LOG2 = 10       // words tested per setting
)(
    input             rst,
    input             clk,

    input             sweep,        // pulse: test all 16 phases, pick the best
    input             step_up,      // pulse: next setting, test it
    input             step_dn,      // pulse: previous setting, test it
    output reg        busy,
    output reg        sweeping,     // settings >= setting are not tested yet
    output reg  [3:0] setting,      // SDRAM clock phase
    output reg [15:0] good,         // phases that passed

    // to tang_sdram
    output reg        sdram_rst,
    input             sdram_init,
    output     [21:0] prog_addr,
    output     [15:0] prog_data,
    output      [1:0] prog_ba,
    output reg        prog_we,
    output reg        prog_rd,
    input             prog_ack,
    input             prog_dst,
    input      [15:0] dout
);

localparam [2:0] S_IDLE = 3'd0,
                 S_RST  = 3'd1,     // hold the controller in reset (new phase settles)
                 S_INIT = 3'd2,     // wait for the SDRAM initialisation
                 S_REQ  = 3'd3,     // request a write or a read
                 S_ACK  = 3'd4,
                 S_DATA = 3'd5,     // read data arrives with prog_dst
                 S_GAP  = 3'd6,     // let the access finish
                 S_PICK = 3'd7;

reg  [2:0] st;
reg [11:0] cnt;
reg [WORDS_LOG2-1:0] idx;
reg [15:0] lfsr;
reg        err, rd_pass, picked;

// Word idx goes to bank idx[1:0]; the rest of idx spreads it over rows and
// columns: L[18:8] is the row and L[7:0] the column in tang_sdram.
wire [WORDS_LOG2-3:0] hi = idx[WORDS_LOG2-1:2];
assign prog_ba   = idx[1:0];
assign prog_addr = { 3'd0, hi, {(19-2*(WORDS_LOG2-2)){1'b0}}, hi };
assign prog_data = lfsr;

wire [15:0] lfsr_nx   = { lfsr[14:0], lfsr[15]^lfsr[13]^lfsr[12]^lfsr[10] };
wire [15:0] lfsr_seed = { 4'h5, setting, 8'hA7 };

// best run search over the 16 results (a run doesn't wrap from 15 to 0:
// the command would then be sampled on a different clock edge)
reg  [4:0] run, best_run;
reg  [3:0] run_start, best_start;
wire       good_now = good[setting];

always @(posedge clk) begin
    if( rst ) begin
        st        <= S_IDLE;
        busy      <= 0;
        sweeping  <= 0;
        setting   <= 4'd9;
        good      <= 0;
        sdram_rst <= 1;
        prog_we   <= 0;
        prog_rd   <= 0;
    end else begin
        cnt <= cnt + 12'd1;
        case( st )
            S_IDLE: begin
                busy <= 0;
                cnt  <= 0;
                if( sweep | step_up | step_dn ) begin
                    busy     <= 1;
                    sweeping <= sweep;
                    picked   <= 0;
                    if( sweep ) good <= 0;
                    setting  <= sweep ? 4'd0 : step_up ? setting + 4'd1 : setting - 4'd1;
                    st       <= S_RST;
                end
            end
            S_RST: begin
                sdram_rst <= 1;
                if( &cnt[10:0] ) begin
                    sdram_rst <= 0;
                    cnt       <= 0;
                    st        <= S_INIT;
                end
            end
            S_INIT: if( cnt[4] && !sdram_init ) begin
                idx     <= 0;
                lfsr    <= lfsr_seed;
                err     <= 0;
                rd_pass <= 0;
                st      <= S_REQ;
            end
            S_REQ: begin
                prog_we <= ~rd_pass;
                prog_rd <=  rd_pass;
                cnt     <= 0;
                st      <= S_ACK;
            end
            S_ACK: if( prog_ack || cnt[8] ) begin
                if( cnt[8] ) err <= 1;
                prog_we <= 0;
                prog_rd <= 0;
                cnt     <= 0;
                st      <= rd_pass ? S_DATA : S_GAP;
            end
            S_DATA: if( prog_dst || cnt[8] ) begin
                if( cnt[8] || dout !== lfsr ) err <= 1;
                cnt <= 0;
                st  <= S_GAP;
            end
            S_GAP: if( cnt[4] ) begin
                lfsr <= lfsr_nx;
                idx  <= idx + 1'd1;
                st   <= S_REQ;
                if( &idx ) begin
                    lfsr    <= lfsr_seed;
                    rd_pass <= 1;
                    if( rd_pass ) begin     // setting done
                        good[setting] <= ~err;
                        cnt <= 0;
                        if( sweeping ) begin
                            setting <= setting + 4'd1;
                            st      <= &setting ? S_PICK : S_RST;
                            if( &setting ) begin
                                sweeping   <= 0;
                                run        <= 0;
                                best_run   <= 0;
                                best_start <= 4'd9;
                            end
                        end else begin
                            st <= S_IDLE;
                        end
                    end
                end
            end
            // setting counts 0..15 here, looking at one result per clock
            S_PICK: if( !picked ) begin
                setting <= setting + 4'd1;
                if( good_now ) begin
                    if( run == 0 ) run_start <= setting;
                    run <= run + 5'd1;
                    if( run >= best_run ) begin
                        best_run   <= run + 5'd1;
                        best_start <= run == 0 ? setting : run_start;
                    end
                end else begin
                    run <= 0;
                end
                if( &setting ) picked <= 1;
            end else begin
                // middle of the longest run, re-initialise and re-test there
                setting <= best_start + best_run[4:1];
                cnt     <= 0;
                st      <= S_RST;
            end
        endcase
    end
end

endmodule
