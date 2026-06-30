`timescale 1ns / 1ps
//============================================================================
// bitonic_sort16
//----------------------------------------------------------------------------
// 16-element bitonic sorting network, pipelined one register per layer.
// Sorts 16 packed {score[W-1:4], index[3:0]} words ASCENDING by score.
//
// A bitonic sort of N=16 has log2(16) = 4 stages and 1+2+3+4 = 10
// compare-exchange layers -> 10-cycle latency, matching the DVCon proposal's
// "16 boxes in 10 clock cycles" hardware-NMS claim (Optimisation 9).
//
// The largest score lands at element N-1 (the best object for NMS top-1).
//============================================================================
module bitonic_sort16 #(
    parameter W = 20
) (
    input  wire             clk,
    input  wire             rst_n,
    input  wire             valid_in,
    input  wire [16*W-1:0]  in_flat,
    output reg              valid_out,
    output reg  [16*W-1:0]  sorted_flat
);
    localparam N = 16;

    // Combinational layer outputs (w*) and pipeline registers (r*)
    wire [N*W-1:0] w1, w2, w3, w4, w5, w6, w7, w8, w9, w10;
    reg  [N*W-1:0] r1, r2, r3, r4, r5, r6, r7, r8, r9, r10;

    // Bitonic compare-exchange schedule for N=16
    bitonic_substage #(N, W, 2,  1) u1 (.in_flat(in_flat), .out_flat(w1));
    bitonic_substage #(N, W, 4,  2) u2 (.in_flat(r1),      .out_flat(w2));
    bitonic_substage #(N, W, 4,  1) u3 (.in_flat(r2),      .out_flat(w3));
    bitonic_substage #(N, W, 8,  4) u4 (.in_flat(r3),      .out_flat(w4));
    bitonic_substage #(N, W, 8,  2) u5 (.in_flat(r4),      .out_flat(w5));
    bitonic_substage #(N, W, 8,  1) u6 (.in_flat(r5),      .out_flat(w6));
    bitonic_substage #(N, W, 16, 8) u7 (.in_flat(r6),      .out_flat(w7));
    bitonic_substage #(N, W, 16, 4) u8 (.in_flat(r7),      .out_flat(w8));
    bitonic_substage #(N, W, 16, 2) u9 (.in_flat(r8),      .out_flat(w9));
    bitonic_substage #(N, W, 16, 1) u10(.in_flat(r9),      .out_flat(w10));

    reg [9:0] vpipe;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            r1 <= 0; r2 <= 0; r3 <= 0; r4 <= 0; r5 <= 0;
            r6 <= 0; r7 <= 0; r8 <= 0; r9 <= 0; r10 <= 0;
            vpipe       <= 10'b0;
            valid_out   <= 1'b0;
            sorted_flat <= 0;
        end else begin
            r1 <= w1; r2 <= w2; r3 <= w3; r4 <= w4; r5 <= w5;
            r6 <= w6; r7 <= w7; r8 <= w8; r9 <= w9; r10 <= w10;
            vpipe       <= {vpipe[8:0], valid_in};
            valid_out   <= vpipe[9];
            sorted_flat <= r10;
        end
    end

endmodule
