`timescale 1ns / 1ps
//============================================================================
// systolic_array_int8
//----------------------------------------------------------------------------
// Real output-stationary INT8 systolic MAC array (NxN processing elements).
//
// This replaces the previous latency-counter placeholder with synthesizable
// logic that infers one DSP48E1 per PE (signed 8x8 multiply + 32-bit
// accumulate). For N=16 this is 256 DSPs - well within the XC7K325T's 840
// DSP48E1 budget - and is the GEMM engine that accelerates the YOLOv8n
// backbone / feature-projection matmuls described in the DVCon proposal.
//
// Dataflow (classic systolic wavefront):
//   - activations (a) enter at column 0 of each row and flow east,
//     one register per PE;
//   - weights (b) enter at row 0 of each column and flow south,
//     one register per PE;
//   - each PE accumulates acc += a * b every cycle 'en' is asserted.
//
// Usage for a tile GEMM: hold the operand pair stationary at every PE (or
// stream them), pulse 'clr' to zero accumulators, then assert 'en' for K
// cycles to accumulate a K-deep dot product into each PE.
//============================================================================
module systolic_array_int8 #(
    parameter N = 16          // PE grid is N rows x N cols
) (
    input  wire                 clk,
    input  wire                 rst_n,
    input  wire                 en,            // accumulate enable
    input  wire                 clr,           // synchronous accumulator clear
    input  wire [N*8-1:0]       a_west_flat,   // N signed INT8 row activations
    input  wire [N*8-1:0]       b_north_flat,  // N signed INT8 col weights
    output wire [N*N*32-1:0]    c_flat         // N*N signed INT32 partial sums
);

    genvar gi, gj;

    // Unpacked west / north operands
    wire signed [7:0] a_west  [0:N-1];
    wire signed [7:0] b_north [0:N-1];
    generate
        for (gi = 0; gi < N; gi = gi + 1) begin : g_unpack
            assign a_west[gi]  = a_west_flat [gi*8 +: 8];
            assign b_north[gi] = b_north_flat[gi*8 +: 8];
        end
    endgenerate

    // Per-PE registered operands and accumulators
    reg signed [7:0]  aH  [0:N-1][0:N-1];   // horizontal (east-flowing) operand
    reg signed [7:0]  bV  [0:N-1][0:N-1];   // vertical   (south-flowing) operand
    reg signed [31:0] acc [0:N-1][0:N-1];   // INT32 accumulator

    integer r, c;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            for (r = 0; r < N; r = r + 1)
                for (c = 0; c < N; c = c + 1) begin
                    aH[r][c]  <= 8'sd0;
                    bV[r][c]  <= 8'sd0;
                    acc[r][c] <= 32'sd0;
                end
        end else begin
            for (r = 0; r < N; r = r + 1) begin
                for (c = 0; c < N; c = c + 1) begin
                    // Operand propagation (systolic wavefront)
                    aH[r][c] <= (c == 0) ? a_west[r]  : aH[r][c-1];
                    bV[r][c] <= (r == 0) ? b_north[c] : bV[r-1][c];
                    // Multiply-accumulate (infers DSP48E1)
                    if (clr)
                        acc[r][c] <= 32'sd0;
                    else if (en)
                        acc[r][c] <= acc[r][c] + aH[r][c] * bV[r][c];
                end
            end
        end
    end

    // Pack accumulators to flat output
    generate
        for (gi = 0; gi < N; gi = gi + 1) begin : g_prow
            for (gj = 0; gj < N; gj = gj + 1) begin : g_pcol
                assign c_flat[(gi*N + gj)*32 +: 32] = acc[gi][gj];
            end
        end
    endgenerate

endmodule
