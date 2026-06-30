`timescale 1ns / 1ps

module axi_master #(
    parameter AXI_ADDR_WIDTH = 64,
    parameter AXI_DATA_WIDTH = 64,
    parameter AXI_ID_WIDTH   = 12,
    parameter BURST_LEN      = 8    // beats per burst (INCR)
) (
    input  wire                        clk,
    input  wire                        rst_n,

    // AXI4 Write Address Channel
    output reg  [AXI_ID_WIDTH-1:0]     m_axi_awid,
    output reg  [AXI_ADDR_WIDTH-1:0]   m_axi_awaddr,
    output reg  [7:0]                  m_axi_awlen,
    output reg  [2:0]                  m_axi_awsize,
    output reg  [1:0]                  m_axi_awburst,
    output reg                         m_axi_awvalid,
    input  wire                        m_axi_awready,

    // AXI4 Write Data Channel
    output reg  [AXI_DATA_WIDTH-1:0]   m_axi_wdata,
    output reg  [AXI_DATA_WIDTH/8-1:0] m_axi_wstrb,
    output reg                         m_axi_wlast,
    output reg                         m_axi_wvalid,
    input  wire                        m_axi_wready,

    // AXI4 Write Response Channel
    input  wire [AXI_ID_WIDTH-1:0]     m_axi_bid,
    input  wire [1:0]                  m_axi_bresp,
    input  wire                        m_axi_bvalid,
    output reg                         m_axi_bready,

    // AXI4 Read Address Channel
    output reg  [AXI_ID_WIDTH-1:0]     m_axi_arid,
    output reg  [AXI_ADDR_WIDTH-1:0]   m_axi_araddr,
    output reg  [7:0]                  m_axi_arlen,
    output reg  [2:0]                  m_axi_arsize,
    output reg  [1:0]                  m_axi_arburst,
    output reg                         m_axi_arvalid,
    input  wire                        m_axi_arready,

    // AXI4 Read Data Channel
    input  wire [AXI_ID_WIDTH-1:0]     m_axi_rid,
    input  wire [AXI_DATA_WIDTH-1:0]   m_axi_rdata,
    input  wire [1:0]                  m_axi_rresp,
    input  wire                        m_axi_rlast,
    input  wire                        m_axi_rvalid,
    output reg                         m_axi_rready,

    // DMA Read interface
    input  wire                        rd_start,
    input  wire [AXI_ADDR_WIDTH-1:0]   rd_addr,
    output reg  [AXI_DATA_WIDTH-1:0]   rd_data,
    output reg                         rd_data_valid,
    output reg                         rd_done,

    // DMA Write interface
    input  wire                        wr_start,
    input  wire [AXI_ADDR_WIDTH-1:0]   wr_addr,
    input  wire [AXI_DATA_WIDTH-1:0]   wr_data,
    input  wire                        wr_data_valid,
    output wire                        wr_data_ready,
    output reg                         wr_done
);

    // Read FSM
    localparam [1:0] RD_IDLE = 2'd0,
                     RD_ADDR = 2'd1,
                     RD_DATA = 2'd2;

    reg [1:0] rd_state;
    reg [7:0] rd_beat_cnt;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            rd_state       <= RD_IDLE;
            m_axi_arid     <= {AXI_ID_WIDTH{1'b0}};
            m_axi_araddr   <= {AXI_ADDR_WIDTH{1'b0}};
            m_axi_arlen    <= 8'd0;
            m_axi_arsize   <= 3'b011; // 8 bytes
            m_axi_arburst  <= 2'b01;  // INCR
            m_axi_arvalid  <= 1'b0;
            m_axi_rready   <= 1'b0;
            rd_data        <= {AXI_DATA_WIDTH{1'b0}};
            rd_data_valid  <= 1'b0;
            rd_done        <= 1'b0;
            rd_beat_cnt    <= 8'd0;
        end else begin
            rd_data_valid <= 1'b0;
            rd_done       <= 1'b0;

            case (rd_state)
                RD_IDLE: begin
                    if (rd_start) begin
                        m_axi_araddr  <= rd_addr;
                        m_axi_arlen   <= BURST_LEN - 1;
                        m_axi_arsize  <= 3'b011;
                        m_axi_arburst <= 2'b01;
                        m_axi_arvalid <= 1'b1;
                        rd_beat_cnt   <= 8'd0;
                        rd_state      <= RD_ADDR;
                    end
                end

                RD_ADDR: begin
                    if (m_axi_arready && m_axi_arvalid) begin
                        m_axi_arvalid <= 1'b0;
                        m_axi_rready  <= 1'b1;
                        rd_state      <= RD_DATA;
                    end
                end

                RD_DATA: begin
                    if (m_axi_rvalid && m_axi_rready) begin
                        rd_data       <= m_axi_rdata;
                        rd_data_valid <= 1'b1;
                        rd_beat_cnt   <= rd_beat_cnt + 1'b1;
                        if (m_axi_rlast) begin
                            m_axi_rready <= 1'b0;
                            rd_done      <= 1'b1;
                            rd_state     <= RD_IDLE;
                        end
                    end
                end

                default: rd_state <= RD_IDLE;
            endcase
        end
    end

    // Write FSM
    localparam [1:0] WR_IDLE = 2'd0,
                     WR_ADDR = 2'd1,
                     WR_DATA = 2'd2,
                     WR_RESP = 2'd3;

    reg [1:0] wr_state;
    reg [7:0] wr_beat_cnt;
    reg [AXI_ADDR_WIDTH-1:0] wr_base_addr;

    // Ready for a new beat whenever the write-data register isn't
    // currently holding an un-acknowledged word - either nothing is in
    // flight yet, or the bus just accepted the previous beat this cycle.
    assign wr_data_ready = (wr_state == WR_DATA) && (!m_axi_wvalid || m_axi_wready);

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            wr_state       <= WR_IDLE;
            m_axi_awid     <= {AXI_ID_WIDTH{1'b0}};
            m_axi_awaddr   <= {AXI_ADDR_WIDTH{1'b0}};
            m_axi_awlen    <= 8'd0;
            m_axi_awsize   <= 3'b011;
            m_axi_awburst  <= 2'b01;
            m_axi_awvalid  <= 1'b0;
            m_axi_wdata    <= {AXI_DATA_WIDTH{1'b0}};
            m_axi_wstrb    <= {(AXI_DATA_WIDTH/8){1'b1}};
            m_axi_wlast    <= 1'b0;
            m_axi_wvalid   <= 1'b0;
            m_axi_bready   <= 1'b0;
            wr_done        <= 1'b0;
            wr_beat_cnt    <= 8'd0;
            wr_base_addr   <= {AXI_ADDR_WIDTH{1'b0}};
        end else begin
            wr_done <= 1'b0;

            case (wr_state)
                WR_IDLE: begin
                    if (wr_start) begin
                        m_axi_awaddr  <= wr_addr;
                        wr_base_addr  <= wr_addr;
                        m_axi_awlen   <= BURST_LEN - 1;
                        m_axi_awsize  <= 3'b011;
                        m_axi_awburst <= 2'b01;
                        m_axi_awvalid <= 1'b1;
                        wr_beat_cnt   <= 8'd0;
                        wr_state      <= WR_ADDR;
                    end
                end

                WR_ADDR: begin
                    if (m_axi_awready && m_axi_awvalid) begin
                        m_axi_awvalid <= 1'b0;
                        wr_state      <= WR_DATA;
                    end
                end

                WR_DATA: begin
                    // Load a new beat only when the upstream producer has
                    // valid data AND this register is free to accept it
                    // (wr_data_ready). This keeps the local beat counter
                    // in lockstep with words actually latched for the bus,
                    // instead of free-running off wr_data_valid alone.
                    if (wr_data_valid && wr_data_ready) begin
                        m_axi_wdata  <= wr_data;
                        m_axi_wstrb  <= {(AXI_DATA_WIDTH/8){1'b1}};
                        m_axi_wvalid <= 1'b1;
                        wr_beat_cnt  <= wr_beat_cnt + 1'b1;
                        m_axi_wlast  <= (wr_beat_cnt == BURST_LEN - 1);
                    end else if (m_axi_wready && m_axi_wvalid) begin
                        m_axi_wvalid <= 1'b0;
                    end

                    if (m_axi_wready && m_axi_wvalid && m_axi_wlast) begin
                        m_axi_wvalid <= 1'b0;
                        m_axi_wlast  <= 1'b0;
                        m_axi_bready <= 1'b1;
                        wr_state     <= WR_RESP;
                    end
                end

                WR_RESP: begin
                    if (m_axi_bvalid && m_axi_bready) begin
                        m_axi_bready <= 1'b0;
                        wr_done      <= 1'b1;
                        wr_state     <= WR_IDLE;
                    end
                end

                default: wr_state <= WR_IDLE;
            endcase
        end
    end

endmodule
