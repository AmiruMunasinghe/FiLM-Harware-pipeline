`timescale 1ns / 1ps

// Fixed-point requantiser shared by the linear layers and the FiLM modulator.
//
// Implements exactly:  q = sat8( relu?( (acc + bias) * M0 + (1 << (shift-1)) ) >>> shift )
// with M0 an unsigned Q-format mantissa in [2^30, 2^31) and shift in [1, 62].
// This mirrors requant() in export_film_hw.py bit for bit, which is what makes
// the xsim-vs-NumPy comparison exact rather than approximate.

module film_requant (
    input  wire signed [31:0] acc,
    input  wire signed [31:0] bias,
    input  wire        [31:0] m0,
    input  wire        [5:0]  shift,
    input  wire               relu_en,
    output wire signed [7:0]  q
);

    wire signed [33:0] a_sum   = acc + bias;                       // 33-bit sum, sign-extended
    wire signed [32:0] m0_s    = {1'b0, m0};                       // M0 is unsigned
    wire signed [66:0] product = a_sum * m0_s;
    wire signed [66:0] rounded = product + ((67'sd1) <<< (shift - 6'd1));
    wire signed [66:0] shifted = rounded >>> shift;

    wire signed [66:0] relued  = (relu_en && shifted < 0) ? 67'sd0 : shifted;

    assign q = (relued > 67'sd127)  ? 8'sd127  :
               (relued < -67'sd128) ? -8'sd128 :
               relued[7:0];

endmodule
