`timescale 1ns / 1ps

module dma_write_engine #(
    parameter DATA_WIDTH = 64,
    parameter ADDR_WIDTH = 64,
    parameter BURST_LEN  = 8
) (
    input  wire                    clk,
    input  wire                    rst_n,

    // Pulses once the buffered burst has been written to DDR3.
    // There is no "start" input: this engine continuously buffers
    // compute_engine results as they arrive (which happens during the
    // FSM's PROCESS state, before WRITE_MEMORY is ever entered) and
    // autonomously issues the AXI burst once 8 results are collected.
    output reg                     done,

    // Address from register file
    input  wire [ADDR_WIDTH-1:0]   addr_out,

    // Data from compute engine
    input  wire [DATA_WIDTH-1:0]   result,
    input  wire                    result_valid,

    // AXI master write interface
    output reg                     axi_wr_start,
    output reg  [ADDR_WIDTH-1:0]   axi_wr_addr,
    output reg  [DATA_WIDTH-1:0]   axi_wr_data,
    output reg                     axi_wr_data_valid,
    input  wire                    axi_wr_done
);

    localparam [1:0] BUFFER = 1'd0,
                     WRITE  = 1'd1;

    reg [1:0] state;
    reg [DATA_WIDTH-1:0] result_buf [0:BURST_LEN-1];
    reg [7:0] wr_idx;
    reg [7:0] rd_idx;

    integer i;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state             <= BUFFER;
            done              <= 1'b0;
            axi_wr_start      <= 1'b0;
            axi_wr_addr       <= {ADDR_WIDTH{1'b0}};
            axi_wr_data       <= {DATA_WIDTH{1'b0}};
            axi_wr_data_valid <= 1'b0;
            wr_idx            <= 8'd0;
            rd_idx            <= 8'd0;
            for (i = 0; i < BURST_LEN; i = i + 1)
                result_buf[i] <= {DATA_WIDTH{1'b0}};
        end else begin
            done              <= 1'b0;
            axi_wr_data_valid <= 1'b0;
            axi_wr_start      <= 1'b0;

            case (state)
                BUFFER: begin
                    if (result_valid) begin
                        result_buf[wr_idx] <= result;
                        wr_idx             <= wr_idx + 1'b1;
                        if (wr_idx == BURST_LEN - 1) begin
                            axi_wr_start <= 1'b1;
                            axi_wr_addr  <= addr_out;
                            rd_idx       <= 8'd0;
                            wr_idx       <= 8'd0;
                            state        <= WRITE;
                        end
                    end
                end

                WRITE: begin
                    if (rd_idx < BURST_LEN) begin
                        axi_wr_data       <= result_buf[rd_idx];
                        axi_wr_data_valid <= 1'b1;
                        rd_idx            <= rd_idx + 1'b1;
                    end
                    if (axi_wr_done) begin
                        done  <= 1'b1;
                        state <= BUFFER;
                    end
                end

                default: state <= BUFFER;
            endcase
        end
    end

endmodule
