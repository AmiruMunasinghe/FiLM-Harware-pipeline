`timescale 1ns / 1ps

module compute_engine #(
    parameter DATA_WIDTH = 64,
    parameter VEC_LEN    = 16   // number of INT8 elements per 64-bit word
) (
    input  wire                    clk,
    input  wire                    rst_n,

    input  wire                    start,
    output reg                     done,

    // Input data from DMA read buffer
    input  wire [DATA_WIDTH-1:0]   data_a,
    input  wire [DATA_WIDTH-1:0]   data_b,
    input  wire                    data_valid,

    // Output data to DMA write buffer
    output reg  [DATA_WIDTH-1:0]   result,
    output reg                     result_valid
);

    // INT8 MAC array: multiply-accumulate pairs of 8-bit elements from A and B,
    // saturate to 8-bit output per element. This models the FastViT pointwise
    // convolution offloaded from the VEGA CPU.

    reg [2:0] cycle_cnt;
    reg       processing;

    integer i;
    reg signed [7:0]  a_elem;
    reg signed [7:0]  b_elem;
    reg signed [15:0] prod;
    reg signed [7:0]  sat;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            done         <= 1'b0;
            result       <= 64'd0;
            result_valid <= 1'b0;
            cycle_cnt    <= 3'd0;
            processing   <= 1'b0;
        end else begin
            result_valid <= 1'b0;
            done         <= 1'b0;

            if (start && !processing) begin
                processing <= 1'b1;
                cycle_cnt  <= 3'd0;
            end

            if (processing && data_valid) begin
                for (i = 0; i < 8; i = i + 1) begin
                    a_elem = data_a[i*8 +: 8];
                    b_elem = data_b[i*8 +: 8];
                    prod   = a_elem * b_elem;
                    // Saturate to signed 8-bit
                    if (prod > 127)
                        sat = 8'd127;
                    else if (prod < -128)
                        sat = -8'd128;
                    else
                        sat = prod[7:0];
                    result[i*8 +: 8] <= sat;
                end
                result_valid <= 1'b1;
                cycle_cnt    <= cycle_cnt + 1'b1;

                if (cycle_cnt == 3'd7) begin
                    done       <= 1'b1;
                    processing <= 1'b0;
                end
            end
        end
    end

endmodule
