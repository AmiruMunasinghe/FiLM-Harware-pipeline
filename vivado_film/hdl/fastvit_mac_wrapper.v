`timescale 1ns / 1ps

// Standalone INT8 GEMM engine computing a REAL MobileCLIP FastViT layer
// (visual.trunk.stages.3.blocks.0.token_mixer.proj — the self-attention
// output projection of stage 3), with genuine pretrained weights held in
// on-chip ROM. This replaces the earlier placeholder wrapper, which merely
// passed input bytes through.
//
// Datapath: film_mac_array (16 lanes x 16 INT8 MACs = 256 MACs/cycle) with
// per-channel INT32 bias + fixed-point requantisation, identical to the
// contract in export_fastvit_hw.py, so the testbench comparison against the
// NumPy golden output is bit-exact.
//
// Interface: stream FV_IN_TILES input rows (16 INT8 each) with in_valid,
// then FV_OUT_TILES output rows appear on out_row/out_valid, followed by a
// one-cycle done pulse.

module fastvit_mac_wrapper #(
    parameter WROM_FILE  = "fastvit_weights_rom.hex",
    parameter RQROM_FILE = "fastvit_requant_rom.hex"
) (
    input  wire         clk,
    input  wire         rst_n,

    input  wire         in_valid,
    input  wire [127:0] in_row,

    output wire         busy,
    output reg          out_valid,
    output reg  [127:0] out_row,
    output reg          done
);

    `include "fastvit_params.vh"

    // ------------------------------------------------------------- memories
    reg [2047:0] wrom  [0:FV_WROM_DEPTH-1];
    reg [1151:0] rqrom [0:FV_RQROM_DEPTH-1];
    reg [127:0]  act   [0:FV_IN_TILES-1];

    initial begin
        $readmemh(WROM_FILE,  wrom);
        $readmemh(RQROM_FILE, rqrom);
    end

    reg  [11:0]   w_addr;
    reg  [2047:0] wrom_q;
    reg  [6:0]    rq_addr;
    reg  [1151:0] rq_q;
    reg  [6:0]    act_raddr;
    reg  [127:0]  act_q;

    always @(posedge clk) begin
        wrom_q <= wrom[w_addr];
        rq_q   <= rqrom[rq_addr];
        act_q  <= act[act_raddr];
    end

    // ------------------------------------------------------------ MAC array
    reg          mac_clr, mac_en;
    wire [511:0] acc_flat;

    film_mac_array u_mac (
        .clk     (clk),
        .clr     (mac_clr),
        .en      (mac_en),
        .act_row (act_q),
        .w_row   (wrom_q),
        .acc_flat(acc_flat)
    );

    reg  [3:0]  lane;
    wire [71:0] rq_lane = rq_q[lane*72 +: 72];
    wire signed [7:0] rq_out;

    film_requant u_rq (
        .acc    ($signed(acc_flat[lane*32 +: 32])),
        .bias   ($signed(rq_lane[31:0])),
        .m0     (rq_lane[63:32]),
        .shift  (rq_lane[69:64]),
        .relu_en(1'b0),
        .q      (rq_out)
    );

    // ---------------------------------------------------------------- FSM
    localparam [2:0] S_LOAD   = 3'd0,
                     S_SETUP  = 3'd1,
                     S_ACC    = 3'd2,
                     S_SETTLE = 3'd3,
                     S_RQ     = 3'd4,
                     S_OUT    = 3'd5,
                     S_DONE   = 3'd6;

    reg [2:0]   state;
    reg [6:0]   in_cnt;
    reg [6:0]   jt;
    reg [6:0]   kt_issue, kt_acc;
    reg [127:0] row_reg;

    assign busy = (state != S_LOAD) || (in_cnt != 0);

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state     <= S_LOAD;
            in_cnt    <= 7'd0;
            jt        <= 7'd0;
            kt_issue  <= 7'd0;
            kt_acc    <= 7'd0;
            lane      <= 4'd0;
            mac_clr   <= 1'b0;
            mac_en    <= 1'b0;
            w_addr    <= 12'd0;
            rq_addr   <= 7'd0;
            act_raddr <= 7'd0;
            row_reg   <= 128'd0;
            out_valid <= 1'b0;
            out_row   <= 128'd0;
            done      <= 1'b0;
        end else begin
            mac_clr   <= 1'b0;
            mac_en    <= 1'b0;
            out_valid <= 1'b0;
            done      <= 1'b0;

            case (state)
                S_LOAD: begin
                    if (in_valid) begin
                        act[in_cnt[5:0]] <= in_row;
                        if (in_cnt == FV_IN_TILES - 1) begin
                            in_cnt <= 7'd0;
                            jt     <= 7'd0;
                            state  <= S_SETUP;
                        end else begin
                            in_cnt <= in_cnt + 7'd1;
                        end
                    end
                end

                S_SETUP: begin
                    mac_clr   <= 1'b1;
                    rq_addr   <= jt[6:0];
                    act_raddr <= 7'd0;
                    w_addr    <= jt * FV_IN_TILES;
                    kt_issue  <= 7'd1;
                    kt_acc    <= 7'd0;
                    state     <= S_ACC;
                end

                S_ACC: begin
                    mac_en <= 1'b1;
                    kt_acc <= kt_acc + 7'd1;
                    if (kt_issue < FV_IN_TILES) begin
                        act_raddr <= kt_issue;
                        w_addr    <= jt * FV_IN_TILES + kt_issue;
                        kt_issue  <= kt_issue + 7'd1;
                    end
                    if (kt_acc == FV_IN_TILES - 1) begin
                        lane  <= 4'd0;
                        state <= S_SETTLE;
                    end
                end

                S_SETTLE: state <= S_RQ;   // final psum lands in the MAC regs

                S_RQ: begin
                    row_reg[lane*8 +: 8] <= rq_out;
                    if (lane == 4'd15)
                        state <= S_OUT;
                    lane <= lane + 4'd1;
                end

                S_OUT: begin
                    out_valid <= 1'b1;
                    out_row   <= row_reg;
                    if (jt == FV_OUT_TILES - 1) begin
                        state <= S_DONE;
                    end else begin
                        jt    <= jt + 7'd1;
                        state <= S_SETUP;
                    end
                end

                S_DONE: begin
                    done  <= 1'b1;
                    state <= S_LOAD;
                end

                default: state <= S_LOAD;
            endcase
        end
    end

endmodule
