`timescale 1ns / 1ps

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

    // Register file interface
    output reg                         reg_wr_en,
    output reg  [5:0]                  reg_wr_addr,
    output reg  [31:0]                 reg_wr_data,
    output reg  [5:0]                  reg_rd_addr,
    input  wire [31:0]                 reg_rd_data
);

    // Base address: 0x20060000 — we use bits [5:0] for register offset
    // AXI4 slave for CPU configuration access

    localparam [1:0] WR_IDLE    = 2'd0,
                     WR_DATA    = 2'd1,
                     WR_RESP    = 2'd2;

    localparam [1:0] RD_IDLE    = 2'd0,
                     RD_DATA    = 2'd1;

    reg [1:0]                  wr_state;
    reg [AXI_ID_WIDTH-1:0]     wr_id;
    reg [5:0]                  wr_offset;

    reg [1:0]                  rd_state;
    reg [AXI_ID_WIDTH-1:0]     rd_id;
    reg [5:0]                  rd_offset;

    // Write FSM
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            wr_state      <= WR_IDLE;
            s_axi_awready <= 1'b0;
            s_axi_wready  <= 1'b0;
            s_axi_bvalid  <= 1'b0;
            s_axi_bid     <= {AXI_ID_WIDTH{1'b0}};
            s_axi_bresp   <= 2'b00;
            reg_wr_en     <= 1'b0;
            reg_wr_addr   <= 6'd0;
            reg_wr_data   <= 32'd0;
            wr_id         <= {AXI_ID_WIDTH{1'b0}};
            wr_offset     <= 6'd0;
        end else begin
            reg_wr_en <= 1'b0;

            case (wr_state)
                WR_IDLE: begin
                    s_axi_awready <= 1'b1;
                    s_axi_bvalid  <= 1'b0;
                    if (s_axi_awvalid && s_axi_awready) begin
                        wr_id         <= s_axi_awid;
                        wr_offset     <= s_axi_awaddr[5:0];
                        s_axi_awready <= 1'b0;
                        s_axi_wready  <= 1'b1;
                        wr_state      <= WR_DATA;
                    end
                end

                WR_DATA: begin
                    if (s_axi_wvalid && s_axi_wready) begin
                        reg_wr_en   <= 1'b1;
                        reg_wr_addr <= wr_offset;
                        reg_wr_data <= s_axi_wdata[31:0];
                        s_axi_wready <= 1'b0;
                        s_axi_bvalid <= 1'b1;
                        s_axi_bid    <= wr_id;
                        s_axi_bresp  <= 2'b00; // OKAY
                        wr_state     <= WR_RESP;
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

    // Read FSM
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            rd_state      <= RD_IDLE;
            s_axi_arready <= 1'b0;
            s_axi_rvalid  <= 1'b0;
            s_axi_rid     <= {AXI_ID_WIDTH{1'b0}};
            s_axi_rdata   <= {AXI_DATA_WIDTH{1'b0}};
            s_axi_rresp   <= 2'b00;
            s_axi_rlast   <= 1'b0;
            reg_rd_addr   <= 6'd0;
            rd_id         <= {AXI_ID_WIDTH{1'b0}};
            rd_offset     <= 6'd0;
        end else begin
            case (rd_state)
                RD_IDLE: begin
                    s_axi_arready <= 1'b1;
                    s_axi_rvalid  <= 1'b0;
                    if (s_axi_arvalid && s_axi_arready) begin
                        rd_id         <= s_axi_arid;
                        rd_offset     <= s_axi_araddr[5:0];
                        reg_rd_addr   <= s_axi_araddr[5:0];
                        s_axi_arready <= 1'b0;
                        rd_state      <= RD_DATA;
                    end
                end

                RD_DATA: begin
                    s_axi_rvalid <= 1'b1;
                    s_axi_rid    <= rd_id;
                    s_axi_rdata  <= {32'd0, reg_rd_data};
                    s_axi_rresp  <= 2'b00; // OKAY
                    s_axi_rlast  <= 1'b1;
                    if (s_axi_rready && s_axi_rvalid) begin
                        s_axi_rvalid <= 1'b0;
                        s_axi_rlast  <= 1'b0;
                        rd_state     <= RD_IDLE;
                    end
                end

                default: rd_state <= RD_IDLE;
            endcase
        end
    end

endmodule
