`timescale 1ns / 1ps

//=============================================================================
// Register file, addressed as 64-bit rows of two 32-bit registers to match
// the SoC's 64-bit AXI data bus:
//
//   row 0 : 0x00 ctrl/status      | 0x04 mode (0=elementwise, 1=FiLM)
//   row 1 : 0x08 FiLM cfg         | 0x0C reserved
//   row 2 : 0x10 input A addr LSB | 0x14 input A addr MSB
//   row 3 : 0x18 reserved         | 0x1C input B addr LSB
//   row 4 : 0x20 input B addr MSB | 0x24 reserved
//   row 5 : 0x28 output addr LSB  | 0x2C output addr MSB
//   row 6 : 0x30 FiLM RESULT (RO) | 0x34 reserved
//
// FiLM cfg (0x08): [3:0]=task_id (0..13), [12:8]=num_objects (1..16)
// FiLM RESULT (0x30, read-only): {16'd0, best_logit[7:0], best_idx[7:0]}
//
// Control/status bit layout follows the official DVCon example accelerator
// so the bare-metal firmware can poll (status & 0x2) for completion:
//   [0]=start (W, auto-clear), [1]=done (R, sticky), [2]=busy (R)
//=============================================================================

module register_file (
    input  wire        clk,
    input  wire        rst_n,

    // Write interface from AXI slave (64-bit row, per-half enables)
    input  wire        wr_lo,
    input  wire        wr_hi,
    input  wire [2:0]  wr_row,
    input  wire [63:0] wr_data,

    // Read interface to AXI slave (combinational row read)
    input  wire [2:0]  rd_row,
    output reg  [63:0] rd_data,

    // Control signals to/from FSM
    output wire        start,
    input  wire        busy,
    input  wire        done,

    // Addresses to DMA engines
    output wire [63:0] input_a_addr,
    output wire [63:0] input_b_addr,
    output wire [63:0] output_addr,

    // FiLM engine configuration / status
    output wire [1:0]  mode,          // 0 = element-wise multiply, 1 = FiLM
    output wire [3:0]  task_id,       // 0..13
    output wire [4:0]  num_objects,   // 1..16
    input  wire [7:0]  film_best_idx,
    input  wire [7:0]  film_best_logit
);

    reg [31:0] ctrl_reg;        // 0x00
    reg [31:0] mode_reg;        // 0x04
    reg [31:0] film_cfg;        // 0x08
    reg [31:0] rsvd_0C;         // 0x0C
    reg [31:0] in_a_addr_lsb;   // 0x10
    reg [31:0] in_a_addr_msb;   // 0x14
    reg [31:0] rsvd_18;         // 0x18
    reg [31:0] in_b_addr_lsb;   // 0x1C
    reg [31:0] in_b_addr_msb;   // 0x20
    reg [31:0] rsvd_24;         // 0x24
    reg [31:0] out_addr_lsb;    // 0x28
    reg [31:0] out_addr_msb;    // 0x2C
                                // 0x30: RESULT (read-only, from film_engine)

    assign start = ctrl_reg[0];
    assign input_a_addr = {in_a_addr_msb, in_a_addr_lsb};
    assign input_b_addr = {in_b_addr_msb, in_b_addr_lsb};
    assign output_addr  = {out_addr_msb, out_addr_lsb};
    assign mode         = mode_reg[1:0];
    assign task_id      = film_cfg[3:0];
    assign num_objects  = film_cfg[12:8];

    // Write logic
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            ctrl_reg      <= 32'd0;
            mode_reg      <= 32'd0;
            film_cfg      <= 32'd0;
            rsvd_0C       <= 32'd0;
            in_a_addr_lsb <= 32'd0;
            in_a_addr_msb <= 32'd0;
            rsvd_18       <= 32'd0;
            in_b_addr_lsb <= 32'd0;
            in_b_addr_msb <= 32'd0;
            rsvd_24       <= 32'd0;
            out_addr_lsb  <= 32'd0;
            out_addr_msb  <= 32'd0;
        end else begin
            // FSM status
            ctrl_reg[2] <= busy;

            // DONE is sticky: controller_fsm only pulses "done" for a
            // single cycle (S_DONE -> S_IDLE), which a polling CPU read
            // can easily miss entirely between AXI transactions. Latch
            // it here and only clear it when the CPU issues the next
            // START, so software is guaranteed to observe completion.
            if (done)
                ctrl_reg[1] <= 1'b1;

            // Auto-clear start once FSM acknowledges
            if (busy)
                ctrl_reg[0] <= 1'b0;

            if (wr_lo) begin
                case (wr_row)
                    3'd0: begin
                        ctrl_reg[0] <= wr_data[0]; // only bit 0 writable
                        if (wr_data[0])
                            ctrl_reg[1] <= 1'b0;   // clear stale DONE on new START
                    end
                    3'd1: film_cfg      <= wr_data[31:0];
                    3'd2: in_a_addr_lsb <= wr_data[31:0];
                    3'd3: rsvd_18       <= wr_data[31:0];
                    3'd4: in_b_addr_msb <= wr_data[31:0];
                    3'd5: out_addr_lsb  <= wr_data[31:0];
                    default: ;          // row 6 (0x30) is read-only RESULT
                endcase
            end

            if (wr_hi) begin
                case (wr_row)
                    3'd0: mode_reg      <= wr_data[63:32];
                    3'd1: rsvd_0C       <= wr_data[63:32];
                    3'd2: in_a_addr_msb <= wr_data[63:32];
                    3'd3: in_b_addr_lsb <= wr_data[63:32];
                    3'd4: rsvd_24       <= wr_data[63:32];
                    3'd5: out_addr_msb  <= wr_data[63:32];
                    default: ;
                endcase
            end
        end
    end

    // Read logic (combinational row read; both 32-bit halves returned so the
    // AXI master samples whichever byte lane its narrow access addresses)
    always @(*) begin
        case (rd_row)
            3'd0: rd_data = {mode_reg,      ctrl_reg};
            3'd1: rd_data = {rsvd_0C,       film_cfg};
            3'd2: rd_data = {in_a_addr_msb, in_a_addr_lsb};
            3'd3: rd_data = {in_b_addr_lsb, rsvd_18};
            3'd4: rd_data = {rsvd_24,       in_b_addr_msb};
            3'd5: rd_data = {out_addr_msb,  out_addr_lsb};
            3'd6: rd_data = {32'd0, 16'd0, film_best_logit, film_best_idx};
            default: rd_data = 64'd0;
        endcase
    end

endmodule
