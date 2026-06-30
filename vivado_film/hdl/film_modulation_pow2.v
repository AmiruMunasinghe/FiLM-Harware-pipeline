`timescale 1ns / 1ps
//============================================================================
// film_modulation_pow2
//----------------------------------------------------------------------------
// Element-wise FiLM modulation:  y = (gamma * x) + beta
//
// Per the DVCon proposal (Optimisation 5, "Power-of-2 Weight Constraints"),
// the FiLM gamma parameters are constrained to exact powers of two during
// QAT. The multiply therefore degenerates into an arithmetic bit-shift,
// consuming ZERO DSP slices - only LUT-based barrel shifters and adders.
//
//   gamma = 2^g   ->   gamma*x = x << g   (g >= 0)
//                                x >>> -g  (g <  0, arithmetic right shift)
//
// 'gsh' is a signed 4-bit exponent per lane (range -8..+7). 'LANES' elements
// are modulated in parallel each cycle. Inputs are signed INT8, the result is
// kept at signed INT16 to preserve headroom before requantisation.
//============================================================================
module film_modulation_pow2 #(
    parameter LANES = 16
) (
    input  wire                  clk,
    input  wire                  rst_n,
    input  wire                  valid_in,
    input  wire [LANES*8-1:0]    x_flat,      // signed INT8 activations
    input  wire [LANES*4-1:0]    gsh_flat,    // signed 4-bit power-of-2 exponents
    input  wire [LANES*8-1:0]    beta_flat,   // signed INT8 shift terms
    output reg                   valid_out,
    output wire [LANES*16-1:0]   y_flat       // signed INT16 results
);

    genvar i;
    generate
        for (i = 0; i < LANES; i = i + 1) begin : g_lane
            wire signed [7:0]  x = x_flat   [i*8 +: 8];
            wire signed [3:0]  g = gsh_flat [i*4 +: 4];
            wire signed [7:0]  b = beta_flat[i*8 +: 8];

            wire signed [15:0] x_ext = {{8{x[7]}}, x};
            wire signed [15:0] b_ext = {{8{b[7]}}, b};

            // gamma * x  via shift (no DSP). g[3] is the sign of the exponent.
            wire signed [15:0] scaled = g[3] ? (x_ext >>> (-g))
                                             : (x_ext <<<  g);
            wire signed [15:0] y_lane = scaled + b_ext;

            reg  signed [15:0] y_reg;          // one driver per lane (legal)
            always @(posedge clk or negedge rst_n) begin
                if (!rst_n)        y_reg <= 16'sd0;
                else if (valid_in) y_reg <= y_lane;
            end

            assign y_flat[i*16 +: 16] = y_reg; // continuous assign, one per slice
        end
    endgenerate

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) valid_out <= 1'b0;
        else        valid_out <= valid_in;
    end

endmodule
