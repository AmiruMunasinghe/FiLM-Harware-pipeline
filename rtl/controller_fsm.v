`timescale 1ns / 1ps

module controller_fsm (
    input  wire        clk,
    input  wire        rst_n,

    // From register file
    input  wire        start,
    input  wire        mode_film,   // 1: FiLM pipeline (self-fetching engine)
    output reg         busy,
    output reg         done,

    // DMA read engine control
    output wire        dma_rd_start,
    input  wire        dma_rd_done,

    // Compute engine control (also drives dma_read_engine's stream_trigger,
    // so buffered input data starts streaming exactly when compute_engine
    // arms itself - see dma_read_engine.v for why this can't be a plain
    // level-held "busy" signal)
    output wire        compute_start,
    input  wire        compute_done,

    // FiLM engine completion (engine is started by compute_start when
    // mode_film=1 and performs its own DMA object fetches internally,
    // so READ_MEMORY is skipped entirely in FiLM mode)
    input  wire        film_done,

    // DMA write engine status. The write engine has no start input - it
    // buffers compute_engine results autonomously and self-triggers its
    // AXI burst once a full batch is collected (see dma_write_engine.v).
    input  wire        dma_wr_done
);

    localparam [2:0] S_IDLE         = 3'd0,
                     S_WAIT_START   = 3'd1,
                     S_READ_MEMORY  = 3'd2,
                     S_PROCESS      = 3'd3,
                     S_WRITE_MEMORY = 3'd4,
                     S_DONE         = 3'd5;

    reg [2:0] state, next_state;
    reg [2:0] state_prev;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n)
            state <= S_IDLE;
        else
            state <= next_state;
    end

    // Track previous state to derive single-cycle entry pulses.
    // The combinational "busy" outputs of this FSM stay high for an
    // entire state's duration, but the DMA/compute sub-modules only
    // arm on a rising edge of their start input from their own IDLE
    // state. A level-held start would re-trigger them the instant they
    // return to IDLE, one cycle before this FSM advances - so start
    // signals must be exactly one cycle wide.
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n)
            state_prev <= S_IDLE;
        else
            state_prev <= state;
    end

    assign dma_rd_start  = (state == S_READ_MEMORY) && (state_prev != S_READ_MEMORY);
    assign compute_start = (state == S_PROCESS)     && (state_prev != S_PROCESS);

    always @(*) begin
        next_state = state;
        busy       = 1'b0;
        done       = 1'b0;

        case (state)
            S_IDLE: begin
                next_state = S_WAIT_START;
            end

            S_WAIT_START: begin
                if (start)
                    next_state = mode_film ? S_PROCESS : S_READ_MEMORY;
            end

            S_READ_MEMORY: begin
                busy = 1'b1;
                if (dma_rd_done)
                    next_state = S_PROCESS;
            end

            S_PROCESS: begin
                busy = 1'b1;
                if (mode_film ? film_done : compute_done)
                    next_state = S_WRITE_MEMORY;
            end

            S_WRITE_MEMORY: begin
                busy = 1'b1;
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
