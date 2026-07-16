`timescale 1ns / 1ps

module dma_read_engine #(
    parameter DATA_WIDTH = 64,
    parameter ADDR_WIDTH = 64,
    parameter BURST_LEN  = 8
) (
    input  wire                    clk,
    input  wire                    rst_n,

    // FSM control
    input  wire                    start,
    output reg                     done,            // pulses once A and B are fully buffered
    input  wire                    stream_trigger,  // pulse to begin streaming buffered data
                                                      // to the compute engine (wired to compute_start
                                                      // so streaming is synchronized with the consumer
                                                      // becoming ready, instead of firing the moment the
                                                      // DMA burst completes)

    // Addresses from register file
    input  wire [ADDR_WIDTH-1:0]   addr_a,
    input  wire [ADDR_WIDTH-1:0]   addr_b,

    // AXI master read interface
    output reg                     axi_rd_start,
    output reg  [ADDR_WIDTH-1:0]   axi_rd_addr,
    input  wire [DATA_WIDTH-1:0]   axi_rd_data,
    input  wire                    axi_rd_data_valid,
    input  wire                    axi_rd_done,

    // Data output to compute engine
    output reg  [DATA_WIDTH-1:0]   data_a,
    output reg  [DATA_WIDTH-1:0]   data_b,
    output reg                     data_valid
);

    localparam [2:0] IDLE        = 3'd0,
                     READ_A      = 3'd1,
                     READ_B      = 3'd2,
                     WAIT_STREAM = 3'd3,
                     STREAM      = 3'd4;

    reg [2:0] state;
    reg [DATA_WIDTH-1:0] buf_a [0:BURST_LEN-1];
    reg [DATA_WIDTH-1:0] buf_b [0:BURST_LEN-1];
    reg [7:0] wr_idx;
    reg [7:0] rd_idx;

    integer i;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state        <= IDLE;
            wr_idx       <= 8'd0;
            rd_idx       <= 8'd0;
            axi_rd_start <= 1'b0;
            axi_rd_addr  <= {ADDR_WIDTH{1'b0}};
            done         <= 1'b0;
            data_valid   <= 1'b0;
            data_a       <= {DATA_WIDTH{1'b0}};
            data_b       <= {DATA_WIDTH{1'b0}};
            for (i = 0; i < BURST_LEN; i = i + 1) begin
                buf_a[i] <= {DATA_WIDTH{1'b0}};
                buf_b[i] <= {DATA_WIDTH{1'b0}};
            end
        end else begin
            done         <= 1'b0;
            data_valid   <= 1'b0;
            axi_rd_start <= 1'b0;

            case (state)
                IDLE: begin
                    if (start) begin
                        axi_rd_start <= 1'b1;
                        axi_rd_addr  <= addr_a;
                        wr_idx       <= 8'd0;
                        state        <= READ_A;
                    end
                end

                READ_A: begin
                    if (axi_rd_data_valid) begin
                        buf_a[wr_idx] <= axi_rd_data;
                        wr_idx        <= wr_idx + 1'b1;
                    end
                    if (axi_rd_done) begin
                        axi_rd_start <= 1'b1;
                        axi_rd_addr  <= addr_b;
                        wr_idx       <= 8'd0;
                        state        <= READ_B;
                    end
                end

                READ_B: begin
                    if (axi_rd_data_valid) begin
                        buf_b[wr_idx] <= axi_rd_data;
                        wr_idx        <= wr_idx + 1'b1;
                    end
                    if (axi_rd_done) begin
                        done   <= 1'b1;
                        rd_idx <= 8'd0;
                        state  <= WAIT_STREAM;
                    end
                end

                WAIT_STREAM: begin
                    if (stream_trigger) begin
                        state <= STREAM;
                    end
                end

                STREAM: begin
                    data_a     <= buf_a[rd_idx];
                    data_b     <= buf_b[rd_idx];
                    data_valid <= 1'b1;
                    rd_idx     <= rd_idx + 1'b1;
                    if (rd_idx == BURST_LEN - 1) begin
                        state <= IDLE;
                    end
                end

                default: state <= IDLE;
            endcase
        end
    end

endmodule
