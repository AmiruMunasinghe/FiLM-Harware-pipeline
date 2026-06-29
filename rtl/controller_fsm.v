`timescale 1ns / 1ps

module controller_fsm (
    input  wire        clk,
    input  wire        rst_n,

    // From register file
    input  wire        start,
    output reg         busy,
    output reg         done,

    // DMA read engine control
    output reg         dma_rd_start,
    input  wire        dma_rd_done,

    // Compute engine control
    output reg         compute_start,
    input  wire        compute_done,

    // DMA write engine control
    output reg         dma_wr_start,
    input  wire        dma_wr_done
);

    localparam [2:0] S_IDLE         = 3'd0,
                     S_WAIT_START   = 3'd1,
                     S_READ_MEMORY  = 3'd2,
                     S_PROCESS      = 3'd3,
                     S_WRITE_MEMORY = 3'd4,
                     S_DONE         = 3'd5;

    reg [2:0] state, next_state;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n)
            state <= S_IDLE;
        else
            state <= next_state;
    end

    always @(*) begin
        next_state    = state;
        busy          = 1'b0;
        done          = 1'b0;
        dma_rd_start  = 1'b0;
        compute_start = 1'b0;
        dma_wr_start  = 1'b0;

        case (state)
            S_IDLE: begin
                next_state = S_WAIT_START;
            end

            S_WAIT_START: begin
                if (start)
                    next_state = S_READ_MEMORY;
            end

            S_READ_MEMORY: begin
                busy         = 1'b1;
                dma_rd_start = 1'b1;
                if (dma_rd_done)
                    next_state = S_PROCESS;
            end

            S_PROCESS: begin
                busy          = 1'b1;
                compute_start = 1'b1;
                if (compute_done)
                    next_state = S_WRITE_MEMORY;
            end

            S_WRITE_MEMORY: begin
                busy         = 1'b1;
                dma_wr_start = 1'b1;
                if (dma_wr_done)
                    next_state = S_DONE;
            end

            S_DONE: begin
                done       = 1'b1;
                next_state = S_IDLE;
            end

            default: next_state = S_IDLE;
        endcase
    end

endmodule
