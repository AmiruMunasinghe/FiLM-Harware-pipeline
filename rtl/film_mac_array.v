`timescale 1ns / 1ps

// 16x16 INT8 MAC array: 16 output lanes, each computing a 16-element signed
// INT8 dot product per cycle into a 32-bit accumulator (256 MACs/cycle).
//
// Weight byte (j*16 + k) of w_row is W[j_tile*16+j][k_tile*16+k]; activation
// byte k of act_row is x[k_tile*16+k]. This layout matches QLayer.rom_rows()
// in export_film_hw.py.
//
// Worst case per layer: 512 accumulation steps x |127*127|*16 per step is
// bounded by 512*127*127*... — for the FiLM dimensions (K <= 512) the
// accumulator magnitude stays below 512*16*127*127 ≈ 1.3e8 < 2^31.

module film_mac_array (
    input  wire          clk,
    input  wire          clr,        // synchronous accumulator clear
    input  wire          en,         // accumulate act_row x w_row this cycle
    input  wire [127:0]  act_row,    // 16 x INT8 activations
    input  wire [2047:0] w_row,      // 16 lanes x 16 INT8 weights
    output wire [511:0]  acc_flat    // 16 x INT32 accumulators
);

    genvar gj;
    generate
        for (gj = 0; gj < 16; gj = gj + 1) begin : g_lane
            reg  signed [31:0] acc;
            wire signed [19:0] psum;

            // 16-product dot product for this lane (combinational tree)
            wire signed [15:0] p0  = $signed(w_row[(gj*16+ 0)*8 +: 8]) * $signed(act_row[ 0*8 +: 8]);
            wire signed [15:0] p1  = $signed(w_row[(gj*16+ 1)*8 +: 8]) * $signed(act_row[ 1*8 +: 8]);
            wire signed [15:0] p2  = $signed(w_row[(gj*16+ 2)*8 +: 8]) * $signed(act_row[ 2*8 +: 8]);
            wire signed [15:0] p3  = $signed(w_row[(gj*16+ 3)*8 +: 8]) * $signed(act_row[ 3*8 +: 8]);
            wire signed [15:0] p4  = $signed(w_row[(gj*16+ 4)*8 +: 8]) * $signed(act_row[ 4*8 +: 8]);
            wire signed [15:0] p5  = $signed(w_row[(gj*16+ 5)*8 +: 8]) * $signed(act_row[ 5*8 +: 8]);
            wire signed [15:0] p6  = $signed(w_row[(gj*16+ 6)*8 +: 8]) * $signed(act_row[ 6*8 +: 8]);
            wire signed [15:0] p7  = $signed(w_row[(gj*16+ 7)*8 +: 8]) * $signed(act_row[ 7*8 +: 8]);
            wire signed [15:0] p8  = $signed(w_row[(gj*16+ 8)*8 +: 8]) * $signed(act_row[ 8*8 +: 8]);
            wire signed [15:0] p9  = $signed(w_row[(gj*16+ 9)*8 +: 8]) * $signed(act_row[ 9*8 +: 8]);
            wire signed [15:0] p10 = $signed(w_row[(gj*16+10)*8 +: 8]) * $signed(act_row[10*8 +: 8]);
            wire signed [15:0] p11 = $signed(w_row[(gj*16+11)*8 +: 8]) * $signed(act_row[11*8 +: 8]);
            wire signed [15:0] p12 = $signed(w_row[(gj*16+12)*8 +: 8]) * $signed(act_row[12*8 +: 8]);
            wire signed [15:0] p13 = $signed(w_row[(gj*16+13)*8 +: 8]) * $signed(act_row[13*8 +: 8]);
            wire signed [15:0] p14 = $signed(w_row[(gj*16+14)*8 +: 8]) * $signed(act_row[14*8 +: 8]);
            wire signed [15:0] p15 = $signed(w_row[(gj*16+15)*8 +: 8]) * $signed(act_row[15*8 +: 8]);

            assign psum = p0 + p1 + p2  + p3  + p4  + p5  + p6  + p7
                        + p8 + p9 + p10 + p11 + p12 + p13 + p14 + p15;

            always @(posedge clk) begin
                if (clr)
                    acc <= 32'sd0;
                else if (en)
                    acc <= acc + psum;
            end

            assign acc_flat[gj*32 +: 32] = acc;
        end
    endgenerate

endmodule
