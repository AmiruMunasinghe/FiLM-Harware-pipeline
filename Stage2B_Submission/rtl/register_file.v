`timescale 1ns / 1ps

module register_file (
    input  wire        clk,
    input  wire        rst_n,

    // Write interface from AXI slave
    input  wire        wr_en,
    input  wire [5:0]  wr_addr,
    input  wire [31:0] wr_data,

    // Read interface to AXI slave
    input  wire [5:0]  rd_addr,
    output reg  [31:0] rd_data,

    // Control signals to/from FSM
    output wire        start,
    input  wire        busy,
    input  wire        done,

    // Addresses to DMA engines
    output wire [63:0] input_a_addr,
    output wire [63:0] input_b_addr,
    output wire [63:0] output_addr
);

    // Register storage
    reg [31:0] ctrl_reg;        // 0x00: [0]=start, [1]=busy, [2]=done
    reg [31:0] rsvd_04;         // 0x04
    reg [31:0] rsvd_08;         // 0x08
    reg [31:0] rsvd_0C;         // 0x0C
    reg [31:0] in_a_addr_lsb;   // 0x10
    reg [31:0] in_a_addr_msb;   // 0x14
    reg [31:0] rsvd_18;         // 0x18
    reg [31:0] in_b_addr_lsb;   // 0x1C
    reg [31:0] in_b_addr_msb;   // 0x20
    reg [31:0] rsvd_24;         // 0x24
    reg [31:0] out_addr_lsb;    // 0x28
    reg [31:0] out_addr_msb;    // 0x2C
    reg [31:0] rsvd_30;         // 0x30

    assign start = ctrl_reg[0];
    assign input_a_addr = {in_a_addr_msb, in_a_addr_lsb};
    assign input_b_addr = {in_b_addr_msb, in_b_addr_lsb};
    assign output_addr  = {out_addr_msb, out_addr_lsb};

    // Write logic
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            ctrl_reg      <= 32'd0;
            rsvd_04       <= 32'd0;
            rsvd_08       <= 32'd0;
            rsvd_0C       <= 32'd0;
            in_a_addr_lsb <= 32'd0;
            in_a_addr_msb <= 32'd0;
            rsvd_18       <= 32'd0;
            in_b_addr_lsb <= 32'd0;
            in_b_addr_msb <= 32'd0;
            rsvd_24       <= 32'd0;
            out_addr_lsb  <= 32'd0;
            out_addr_msb  <= 32'd0;
            rsvd_30       <= 32'd0;
        end else begin
            // FSM status
            ctrl_reg[1] <= busy;

            // DONE is sticky: controller_fsm only pulses "done" for a
            // single cycle (S_DONE -> S_IDLE), which a polling CPU read
            // can easily miss entirely between AXI transactions. Latch
            // it here and only clear it when the CPU issues the next
            // START, so software is guaranteed to observe completion.
            if (done)
                ctrl_reg[2] <= 1'b1;

            // Auto-clear start once FSM acknowledges
            if (busy)
                ctrl_reg[0] <= 1'b0;

            if (wr_en) begin
                case (wr_addr)
                    6'h00: begin
                        ctrl_reg[0] <= wr_data[0]; // only bit 0 writable
                        if (wr_data[0])
                            ctrl_reg[2] <= 1'b0;   // clear stale DONE on new START
                    end
                    6'h04: rsvd_04        <= wr_data;
                    6'h08: rsvd_08        <= wr_data;
                    6'h0C: rsvd_0C        <= wr_data;
                    6'h10: in_a_addr_lsb  <= wr_data;
                    6'h14: in_a_addr_msb  <= wr_data;
                    6'h18: rsvd_18        <= wr_data;
                    6'h1C: in_b_addr_lsb  <= wr_data;
                    6'h20: in_b_addr_msb  <= wr_data;
                    6'h24: rsvd_24        <= wr_data;
                    6'h28: out_addr_lsb   <= wr_data;
                    6'h2C: out_addr_msb   <= wr_data;
                    6'h30: rsvd_30        <= wr_data;
                    default: ;
                endcase
            end
        end
    end

    // Read logic
    always @(*) begin
        case (rd_addr)
            6'h00: rd_data = ctrl_reg;
            6'h04: rd_data = rsvd_04;
            6'h08: rd_data = rsvd_08;
            6'h0C: rd_data = rsvd_0C;
            6'h10: rd_data = in_a_addr_lsb;
            6'h14: rd_data = in_a_addr_msb;
            6'h18: rd_data = rsvd_18;
            6'h1C: rd_data = in_b_addr_lsb;
            6'h20: rd_data = in_b_addr_msb;
            6'h24: rd_data = rsvd_24;
            6'h28: rd_data = out_addr_lsb;
            6'h2C: rd_data = out_addr_msb;
            6'h30: rd_data = rsvd_30;
            default: rd_data = 32'd0;
        endcase
    end

endmodule
