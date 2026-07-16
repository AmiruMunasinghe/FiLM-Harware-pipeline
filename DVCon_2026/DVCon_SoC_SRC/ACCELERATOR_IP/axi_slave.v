`timescale 1ns / 1ps

//=============================================================================
// AXI4 slave for CPU configuration access.
// Base address: 0x20040000 — address bits [5:0] select the register offset.
//
// Supports the full VEGA SoC AXI4 slave requirements:
//   - 64-bit data bus with correct byte-lane handling: a narrow (32-bit)
//     access to an odd word offset (addr[2]=1) uses wdata[63:32]/wstrb[7:4],
//     and reads always return the full 64-bit register row so the master
//     samples the addressed lane.
//   - Bursts of any length (AWLEN/ARLEN): INCR advances the register offset
//     per beat; FIXED holds it. (WRAP is treated as INCR — the entire
//     register file fits inside one 64-byte wrap container.)
//=============================================================================

module axi_slave #(
    parameter AXI_ADDR_WIDTH = 64,
    parameter AXI_DATA_WIDTH = 64,
    parameter AXI_ID_WIDTH   = 12
) (
    input  wire                        clk,
    input  wire                        rst_n,

    // AXI4 Write Address Channel
    input  wire [AXI_ID_WIDTH-1:0]     s_axi_awid,
    input  wire [AXI_ADDR_WIDTH-1:0]   s_axi_awaddr,
    input  wire [7:0]                  s_axi_awlen,
    input  wire [2:0]                  s_axi_awsize,
    input  wire [1:0]                  s_axi_awburst,
    input  wire                        s_axi_awvalid,
    output reg                         s_axi_awready,

    // AXI4 Write Data Channel
    input  wire [AXI_DATA_WIDTH-1:0]   s_axi_wdata,
    input  wire [AXI_DATA_WIDTH/8-1:0] s_axi_wstrb,
    input  wire                        s_axi_wlast,
    input  wire                        s_axi_wvalid,
    output reg                         s_axi_wready,

    // AXI4 Write Response Channel
    output reg  [AXI_ID_WIDTH-1:0]     s_axi_bid,
    output reg  [1:0]                  s_axi_bresp,
    output reg                         s_axi_bvalid,
    input  wire                        s_axi_bready,

    // AXI4 Read Address Channel
    input  wire [AXI_ID_WIDTH-1:0]     s_axi_arid,
    input  wire [AXI_ADDR_WIDTH-1:0]   s_axi_araddr,
    input  wire [7:0]                  s_axi_arlen,
    input  wire [2:0]                  s_axi_arsize,
    input  wire [1:0]                  s_axi_arburst,
    input  wire                        s_axi_arvalid,
    output reg                         s_axi_arready,

    // AXI4 Read Data Channel
    output reg  [AXI_ID_WIDTH-1:0]     s_axi_rid,
    output reg  [AXI_DATA_WIDTH-1:0]   s_axi_rdata,
    output reg  [1:0]                  s_axi_rresp,
    output reg                         s_axi_rlast,
    output reg                         s_axi_rvalid,
    input  wire                        s_axi_rready,

    // Register file interface (64-bit row = two 32-bit registers)
    output reg                         reg_wr_lo,     // write row low  word (offset row*8)
    output reg                         reg_wr_hi,     // write row high word (offset row*8+4)
    output reg  [2:0]                  reg_wr_row,
    output reg  [63:0]                 reg_wr_data,
    output reg  [2:0]                  reg_rd_row,
    input  wire [63:0]                 reg_rd_data
);

    localparam [1:0] WR_IDLE = 2'd0,
                     WR_DATA = 2'd1,
                     WR_RESP = 2'd2;

    localparam [1:0] RD_IDLE = 2'd0,
                     RD_LOAD = 2'd1,
                     RD_DATA = 2'd2;

    localparam [1:0] BURST_FIXED = 2'b00;

    reg [1:0]              wr_state;
    reg [AXI_ID_WIDTH-1:0] wr_id;
    reg [5:0]              wr_addr;
    reg [2:0]              wr_size;
    reg [1:0]              wr_burst;

    reg [1:0]              rd_state;
    reg [AXI_ID_WIDTH-1:0] rd_id;
    reg [5:0]              rd_addr;
    reg [7:0]              rd_beats_left;
    reg [2:0]              rd_size;
    reg [1:0]              rd_burst;

    // Write FSM
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            wr_state      <= WR_IDLE;
            s_axi_awready <= 1'b0;
            s_axi_wready  <= 1'b0;
            s_axi_bvalid  <= 1'b0;
            s_axi_bid     <= {AXI_ID_WIDTH{1'b0}};
            s_axi_bresp   <= 2'b00;
            reg_wr_lo     <= 1'b0;
            reg_wr_hi     <= 1'b0;
            reg_wr_row    <= 3'd0;
            reg_wr_data   <= 64'd0;
            wr_id         <= {AXI_ID_WIDTH{1'b0}};
            wr_addr       <= 6'd0;
            wr_size       <= 3'd0;
            wr_burst      <= 2'b00;
        end else begin
            reg_wr_lo <= 1'b0;
            reg_wr_hi <= 1'b0;

            case (wr_state)
                WR_IDLE: begin
                    s_axi_awready <= 1'b1;
                    s_axi_bvalid  <= 1'b0;
                    if (s_axi_awvalid && s_axi_awready) begin
                        wr_id         <= s_axi_awid;
                        wr_addr       <= s_axi_awaddr[5:0];
                        wr_size       <= s_axi_awsize;
                        wr_burst      <= s_axi_awburst;
                        s_axi_awready <= 1'b0;
                        s_axi_wready  <= 1'b1;
                        wr_state      <= WR_DATA;
                    end
                end

                WR_DATA: begin
                    if (s_axi_wvalid && s_axi_wready) begin
                        // Byte lanes select which 32-bit half of the row is
                        // written; a 64-bit beat (wstrb=FF) writes both.
                        reg_wr_row  <= wr_addr[5:3];
                        reg_wr_data <= s_axi_wdata;
                        reg_wr_lo   <= |s_axi_wstrb[3:0];
                        reg_wr_hi   <= |s_axi_wstrb[7:4];

                        if (s_axi_wlast) begin
                            s_axi_wready <= 1'b0;
                            s_axi_bvalid <= 1'b1;
                            s_axi_bid    <= wr_id;
                            s_axi_bresp  <= 2'b00; // OKAY
                            wr_state     <= WR_RESP;
                        end else if (wr_burst != BURST_FIXED) begin
                            wr_addr <= wr_addr + (6'd1 << wr_size);
                        end
                    end
                end

                WR_RESP: begin
                    if (s_axi_bready && s_axi_bvalid) begin
                        s_axi_bvalid <= 1'b0;
                        wr_state     <= WR_IDLE;
                    end
                end

                default: wr_state <= WR_IDLE;
            endcase
        end
    end

    // Read FSM: one idle cycle between beats (RD_LOAD) lets the addressed
    // row propagate through the combinational register-file read port.
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            rd_state      <= RD_IDLE;
            s_axi_arready <= 1'b0;
            s_axi_rvalid  <= 1'b0;
            s_axi_rid     <= {AXI_ID_WIDTH{1'b0}};
            s_axi_rdata   <= {AXI_DATA_WIDTH{1'b0}};
            s_axi_rresp   <= 2'b00;
            s_axi_rlast   <= 1'b0;
            reg_rd_row    <= 3'd0;
            rd_id         <= {AXI_ID_WIDTH{1'b0}};
            rd_addr       <= 6'd0;
            rd_beats_left <= 8'd0;
            rd_size       <= 3'd0;
            rd_burst      <= 2'b00;
        end else begin
            case (rd_state)
                RD_IDLE: begin
                    s_axi_arready <= 1'b1;
                    s_axi_rvalid  <= 1'b0;
                    if (s_axi_arvalid && s_axi_arready) begin
                        rd_id         <= s_axi_arid;
                        rd_addr       <= s_axi_araddr[5:0];
                        reg_rd_row    <= s_axi_araddr[5:3];
                        rd_beats_left <= s_axi_arlen;
                        rd_size       <= s_axi_arsize;
                        rd_burst      <= s_axi_arburst;
                        s_axi_arready <= 1'b0;
                        rd_state      <= RD_LOAD;
                    end
                end

                RD_LOAD: begin
                    // Register-file read data for reg_rd_row is now stable
                    s_axi_rvalid <= 1'b1;
                    s_axi_rid    <= rd_id;
                    s_axi_rdata  <= reg_rd_data;
                    s_axi_rresp  <= 2'b00; // OKAY
                    s_axi_rlast  <= (rd_beats_left == 8'd0);
                    rd_state     <= RD_DATA;
                end

                RD_DATA: begin
                    if (s_axi_rready && s_axi_rvalid) begin
                        s_axi_rvalid <= 1'b0;
                        s_axi_rlast  <= 1'b0;
                        if (rd_beats_left == 8'd0) begin
                            rd_state <= RD_IDLE;
                        end else begin
                            rd_beats_left <= rd_beats_left - 8'd1;
                            if (rd_burst != BURST_FIXED) begin
                                rd_addr    <= rd_addr + (6'd1 << rd_size);
                                reg_rd_row <= (rd_addr + (6'd1 << rd_size)) >> 3;
                            end
                            rd_state <= RD_LOAD;
                        end
                    end
                end

                default: rd_state <= RD_IDLE;
            endcase
        end
    end

endmodule
