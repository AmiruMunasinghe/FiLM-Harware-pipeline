`timescale 1ns / 1ps

// Multi-burst object-embedding fetcher for the FiLM engine.
//
// One object embedding is 512 bytes = 64 x 64-bit words = 8 consecutive
// 8-beat INCR bursts. On each req pulse this module issues the 8 bursts
// back-to-back through the (single-burst) axi_master read port and streams
// every received word straight to the film_engine, then pulses done.

module film_dma_fetch #(
    parameter ADDR_WIDTH     = 64,
    parameter DATA_WIDTH     = 64,
    parameter BURST_LEN      = 8,
    parameter BURSTS_PER_REQ = 8
) (
    input  wire                  clk,
    input  wire                  rst_n,

    // From film_engine
    input  wire                  req,          // pulse
    input  wire [ADDR_WIDTH-1:0] addr,         // object base address
    output reg                   done,         // pulse: all bursts complete

    // To axi_master read port
    output reg                   axi_rd_start,
    output reg  [ADDR_WIDTH-1:0] axi_rd_addr,
    input  wire [DATA_WIDTH-1:0] axi_rd_data,
    input  wire                  axi_rd_data_valid,
    input  wire                  axi_rd_done,

    // Word stream to film_engine
    output wire [DATA_WIDTH-1:0] data,
    output wire                  valid
);

    localparam BYTES_PER_BURST = BURST_LEN * (DATA_WIDTH / 8);

    localparam [0:0] IDLE = 1'b0,
                     BUSY = 1'b1;

    reg        state;
    reg [3:0]  burst_cnt;
    reg [ADDR_WIDTH-1:0] base;

    assign data  = axi_rd_data;
    assign valid = axi_rd_data_valid && (state == BUSY);

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state        <= IDLE;
            burst_cnt    <= 4'd0;
            base         <= {ADDR_WIDTH{1'b0}};
            axi_rd_start <= 1'b0;
            axi_rd_addr  <= {ADDR_WIDTH{1'b0}};
            done         <= 1'b0;
        end else begin
            axi_rd_start <= 1'b0;
            done         <= 1'b0;

            case (state)
                IDLE: begin
                    if (req) begin
                        base         <= addr;
                        burst_cnt    <= 4'd0;
                        axi_rd_start <= 1'b1;
                        axi_rd_addr  <= addr;
                        state        <= BUSY;
                    end
                end

                BUSY: begin
                    if (axi_rd_done) begin
                        if (burst_cnt == BURSTS_PER_REQ - 1) begin
                            done  <= 1'b1;
                            state <= IDLE;
                        end else begin
                            burst_cnt    <= burst_cnt + 4'd1;
                            axi_rd_start <= 1'b1;
                            axi_rd_addr  <= base + (burst_cnt + 4'd1) * BYTES_PER_BURST;
                        end
                    end
                end
            endcase
        end
    end

endmodule
