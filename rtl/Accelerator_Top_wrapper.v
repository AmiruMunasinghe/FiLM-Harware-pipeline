`timescale 1ns / 1ps
//=============================================================================
// Accelerator_Top
//
// Drop-in replacement for the DVCon 2026 example accelerator. The module
// name and port list match the Accelerator_Top component declaration in
// DVCon_SoC_SRC/TOP/Top.vhd exactly, so Top.vhd needs no modification.
//
// Wraps accelerator_core (FiLM task-conditioned reasoning accelerator with a
// legacy INT8 element-wise multiply mode):
//   - AXI4 slave  @ 0x20040000 : control/status, mode/FiLM config, addresses
//   - AXI4 master              : DMA bursts to SoC internal RAM (0x20000+)
//
// Master-side AxPROT/AxCACHE/AxQOS/AxLOCK are not used by the DMA engines
// and are tied to normal non-cacheable defaults here.
//=============================================================================

module Accelerator_Top (
    input  wire         s_axi_aclk,
    input  wire         s_axi_aresetn,

    //----- Master Write Address Channel ------
    output wire         m_axi_awvalid,
    output wire [11:0]  m_axi_awid,
    output wire [7:0]   m_axi_awlen,
    output wire [2:0]   m_axi_awsize,
    output wire [1:0]   m_axi_awburst,
    output wire [0:0]   m_axi_awlock,
    output wire [3:0]   m_axi_awcache,
    output wire [3:0]   m_axi_awqos,
    output wire [63:0]  m_axi_awaddr,
    output wire [2:0]   m_axi_awprot,
    input  wire         m_axi_awready,

    //----- Master Write Data Channel ------
    output wire         m_axi_wvalid,
    output wire         m_axi_wlast,
    output wire [63:0]  m_axi_wdata,
    output wire [7:0]   m_axi_wstrb,
    input  wire         m_axi_wready,

    //----- Master Write Response Channel ------
    output wire         m_axi_bready,
    input  wire         m_axi_bvalid,
    input  wire [11:0]  m_axi_bid,
    input  wire [1:0]   m_axi_bresp,

    //----- Master Read Address Channel ------
    output wire         m_axi_arvalid,
    output wire [11:0]  m_axi_arid,
    output wire [7:0]   m_axi_arlen,
    output wire [2:0]   m_axi_arsize,
    output wire [1:0]   m_axi_arburst,
    output wire [0:0]   m_axi_arlock,
    output wire [3:0]   m_axi_arcache,
    output wire [3:0]   m_axi_arqos,
    output wire [63:0]  m_axi_araddr,
    output wire [2:0]   m_axi_arprot,
    input  wire         m_axi_arready,

    //----- Master Read Data Channel ------
    output wire         m_axi_rready,
    input  wire         m_axi_rvalid,
    input  wire [11:0]  m_axi_rid,
    input  wire         m_axi_rlast,
    input  wire [1:0]   m_axi_rresp,
    input  wire [63:0]  m_axi_rdata,

    //----- Slave Write Address Channel ------
    input  wire [11:0]  s_axi_awid,
    input  wire [63:0]  s_axi_awaddr,
    input  wire [7:0]   s_axi_awlen,
    input  wire [2:0]   s_axi_awsize,
    input  wire [1:0]   s_axi_awburst,
    input  wire         s_axi_awlock,
    input  wire [3:0]   s_axi_awcache,
    input  wire [2:0]   s_axi_awprot,
    input  wire [3:0]   s_axi_awqos,
    input  wire         s_axi_awvalid,
    output wire         s_axi_awready,

    //----- Slave Write Data Channel ------
    input  wire [63:0]  s_axi_wdata,
    input  wire [7:0]   s_axi_wstrb,
    input  wire         s_axi_wlast,
    input  wire         s_axi_wvalid,
    output wire         s_axi_wready,

    //----- Slave Write Response Channel ------
    input  wire         s_axi_bready,
    output wire [11:0]  s_axi_bid,
    output wire [1:0]   s_axi_bresp,
    output wire         s_axi_bvalid,

    //----- Slave Read Address Channel ------
    input  wire [11:0]  s_axi_arid,
    input  wire [63:0]  s_axi_araddr,
    input  wire [7:0]   s_axi_arlen,
    input  wire [2:0]   s_axi_arsize,
    input  wire [1:0]   s_axi_arburst,
    input  wire         s_axi_arlock,
    input  wire [3:0]   s_axi_arcache,
    input  wire [2:0]   s_axi_arprot,
    input  wire [3:0]   s_axi_arqos,
    input  wire         s_axi_arvalid,
    output wire         s_axi_arready,

    //----- Slave Read Data Channel ------
    input  wire         s_axi_rready,
    output wire [11:0]  s_axi_rid,
    output wire [63:0]  s_axi_rdata,
    output wire [1:0]   s_axi_rresp,
    output wire         s_axi_rlast,
    output wire         s_axi_rvalid
);

    // Master-side sideband signals: normal, non-cacheable, unprivileged
    assign m_axi_awlock  = 1'b0;
    assign m_axi_awcache = 4'b0011;
    assign m_axi_awqos   = 4'b0000;
    assign m_axi_awprot  = 3'b000;
    assign m_axi_arlock  = 1'b0;
    assign m_axi_arcache = 4'b0011;
    assign m_axi_arqos   = 4'b0000;
    assign m_axi_arprot  = 3'b000;

    accelerator_core #(
        .AXI_ADDR_WIDTH (64),
        .AXI_DATA_WIDTH (64),
        .AXI_ID_WIDTH   (12),
        .BURST_LEN      (8)
    ) u_accelerator (
        .clk            (s_axi_aclk),
        .rst_n          (s_axi_aresetn),

        // AXI4 slave (CPU configuration)
        .s_axi_awid     (s_axi_awid),
        .s_axi_awaddr   (s_axi_awaddr),
        .s_axi_awlen    (s_axi_awlen),
        .s_axi_awsize   (s_axi_awsize),
        .s_axi_awburst  (s_axi_awburst),
        .s_axi_awvalid  (s_axi_awvalid),
        .s_axi_awready  (s_axi_awready),
        .s_axi_wdata    (s_axi_wdata),
        .s_axi_wstrb    (s_axi_wstrb),
        .s_axi_wlast    (s_axi_wlast),
        .s_axi_wvalid   (s_axi_wvalid),
        .s_axi_wready   (s_axi_wready),
        .s_axi_bid      (s_axi_bid),
        .s_axi_bresp    (s_axi_bresp),
        .s_axi_bvalid   (s_axi_bvalid),
        .s_axi_bready   (s_axi_bready),
        .s_axi_arid     (s_axi_arid),
        .s_axi_araddr   (s_axi_araddr),
        .s_axi_arlen    (s_axi_arlen),
        .s_axi_arsize   (s_axi_arsize),
        .s_axi_arburst  (s_axi_arburst),
        .s_axi_arvalid  (s_axi_arvalid),
        .s_axi_arready  (s_axi_arready),
        .s_axi_rid      (s_axi_rid),
        .s_axi_rdata    (s_axi_rdata),
        .s_axi_rresp    (s_axi_rresp),
        .s_axi_rlast    (s_axi_rlast),
        .s_axi_rvalid   (s_axi_rvalid),
        .s_axi_rready   (s_axi_rready),

        // AXI4 master (DMA to internal RAM)
        .m_axi_awid     (m_axi_awid),
        .m_axi_awaddr   (m_axi_awaddr),
        .m_axi_awlen    (m_axi_awlen),
        .m_axi_awsize   (m_axi_awsize),
        .m_axi_awburst  (m_axi_awburst),
        .m_axi_awvalid  (m_axi_awvalid),
        .m_axi_awready  (m_axi_awready),
        .m_axi_wdata    (m_axi_wdata),
        .m_axi_wstrb    (m_axi_wstrb),
        .m_axi_wlast    (m_axi_wlast),
        .m_axi_wvalid   (m_axi_wvalid),
        .m_axi_wready   (m_axi_wready),
        .m_axi_bid      (m_axi_bid),
        .m_axi_bresp    (m_axi_bresp),
        .m_axi_bvalid   (m_axi_bvalid),
        .m_axi_bready   (m_axi_bready),
        .m_axi_arid     (m_axi_arid),
        .m_axi_araddr   (m_axi_araddr),
        .m_axi_arlen    (m_axi_arlen),
        .m_axi_arsize   (m_axi_arsize),
        .m_axi_arburst  (m_axi_arburst),
        .m_axi_arvalid  (m_axi_arvalid),
        .m_axi_arready  (m_axi_arready),
        .m_axi_rid      (m_axi_rid),
        .m_axi_rdata    (m_axi_rdata),
        .m_axi_rresp    (m_axi_rresp),
        .m_axi_rlast    (m_axi_rlast),
        .m_axi_rvalid   (m_axi_rvalid),
        .m_axi_rready   (m_axi_rready)
    );

endmodule
