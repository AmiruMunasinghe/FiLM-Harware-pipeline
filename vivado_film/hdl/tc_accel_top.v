`timescale 1ns / 1ps
//============================================================================
// tc_accel_top
//----------------------------------------------------------------------------
// Top-level integration of the task-aware-detection accelerator's three
// custom hardware blocks, as proposed for the Kintex-7 (XC7K325T) on the
// Genesys-2 board:
//
//   1. systolic_array_int8  - 16x16 INT8 GEMM engine (YOLO backbone matmuls)
//   2. film_modulation_pow2 - power-of-2 FiLM gamma/beta unit (~0 DSP)
//   3. bitonic_sort16       - hardware NMS top-1 sorter (10-layer network)
//
// This wrapper exists to characterise the *aggregate* resource footprint and
// timing of the architecture on the target part (out-of-context synthesis).
// The blocks are exposed in parallel; full datapath stitching (requant, BRAM
// weight feed, AXI control) is deferred to Stage 3 integration.
//============================================================================
module tc_accel_top #(
    parameter N     = 16,
    parameter LANES = 16,
    parameter NMS_W = 20
) (
    input  wire                 clk,
    input  wire                 rst_n,

    // --- Systolic GEMM core ---
    input  wire                 gemm_en,
    input  wire                 gemm_clr,
    input  wire [N*8-1:0]       gemm_a_west,
    input  wire [N*8-1:0]       gemm_b_north,
    output wire [N*N*32-1:0]    gemm_c,

    // --- FiLM modulation unit ---
    input  wire                 film_valid_in,
    input  wire [LANES*8-1:0]   film_x,
    input  wire [LANES*4-1:0]   film_gsh,
    input  wire [LANES*8-1:0]   film_beta,
    output wire                 film_valid_out,
    output wire [LANES*16-1:0]  film_y,

    // --- Hardware NMS (bitonic sort) ---
    input  wire                 nms_valid_in,
    input  wire [16*NMS_W-1:0]  nms_in,
    output wire                 nms_valid_out,
    output wire [16*NMS_W-1:0]  nms_sorted,
    output wire [NMS_W-1:0]     nms_best   // highest-score element (index N-1)
);

    systolic_array_int8 #(.N(N)) u_gemm (
        .clk          (clk),
        .rst_n        (rst_n),
        .en           (gemm_en),
        .clr          (gemm_clr),
        .a_west_flat  (gemm_a_west),
        .b_north_flat (gemm_b_north),
        .c_flat       (gemm_c)
    );

    film_modulation_pow2 #(.LANES(LANES)) u_film (
        .clk       (clk),
        .rst_n     (rst_n),
        .valid_in  (film_valid_in),
        .x_flat    (film_x),
        .gsh_flat  (film_gsh),
        .beta_flat (film_beta),
        .valid_out (film_valid_out),
        .y_flat    (film_y)
    );

    bitonic_sort16 #(.W(NMS_W)) u_nms (
        .clk         (clk),
        .rst_n       (rst_n),
        .valid_in    (nms_valid_in),
        .in_flat     (nms_in),
        .valid_out   (nms_valid_out),
        .sorted_flat (nms_sorted)
    );

    // Ascending sort -> largest score sits at element N-1
    assign nms_best = nms_sorted[15*NMS_W +: NMS_W];

endmodule
