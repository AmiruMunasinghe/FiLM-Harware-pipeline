`timescale 1ns / 1ps

module accelerator_top #(
    parameter AXI_ADDR_WIDTH = 64,
    parameter AXI_DATA_WIDTH = 64,
    parameter AXI_ID_WIDTH   = 12,
    parameter BURST_LEN      = 8,
    parameter WROM_FILE      = "weights_rom.hex",
    parameter RQROM_FILE     = "requant_rom.hex",
    parameter TEMB_FILE      = "text_emb_rom.hex"
) (
    input  wire                        clk,
    input  wire                        rst_n,

    // =========================================================
    // AXI4 Slave Interface (CPU configuration, base 0x20060000)
    // =========================================================
    input  wire [AXI_ID_WIDTH-1:0]     s_axi_awid,
    input  wire [AXI_ADDR_WIDTH-1:0]   s_axi_awaddr,
    input  wire [7:0]                  s_axi_awlen,
    input  wire [2:0]                  s_axi_awsize,
    input  wire [1:0]                  s_axi_awburst,
    input  wire                        s_axi_awvalid,
    output wire                        s_axi_awready,

    input  wire [AXI_DATA_WIDTH-1:0]   s_axi_wdata,
    input  wire [AXI_DATA_WIDTH/8-1:0] s_axi_wstrb,
    input  wire                        s_axi_wlast,
    input  wire                        s_axi_wvalid,
    output wire                        s_axi_wready,

    output wire [AXI_ID_WIDTH-1:0]     s_axi_bid,
    output wire [1:0]                  s_axi_bresp,
    output wire                        s_axi_bvalid,
    input  wire                        s_axi_bready,

    input  wire [AXI_ID_WIDTH-1:0]     s_axi_arid,
    input  wire [AXI_ADDR_WIDTH-1:0]   s_axi_araddr,
    input  wire [7:0]                  s_axi_arlen,
    input  wire [2:0]                  s_axi_arsize,
    input  wire [1:0]                  s_axi_arburst,
    input  wire                        s_axi_arvalid,
    output wire                        s_axi_arready,

    output wire [AXI_ID_WIDTH-1:0]     s_axi_rid,
    output wire [AXI_DATA_WIDTH-1:0]   s_axi_rdata,
    output wire [1:0]                  s_axi_rresp,
    output wire                        s_axi_rlast,
    output wire                        s_axi_rvalid,
    input  wire                        s_axi_rready,

    // =========================================================
    // AXI4 Master Interface (DMA to DDR3, base 0x80000000)
    // =========================================================
    output wire [AXI_ID_WIDTH-1:0]     m_axi_awid,
    output wire [AXI_ADDR_WIDTH-1:0]   m_axi_awaddr,
    output wire [7:0]                  m_axi_awlen,
    output wire [2:0]                  m_axi_awsize,
    output wire [1:0]                  m_axi_awburst,
    output wire                        m_axi_awvalid,
    input  wire                        m_axi_awready,

    output wire [AXI_DATA_WIDTH-1:0]   m_axi_wdata,
    output wire [AXI_DATA_WIDTH/8-1:0] m_axi_wstrb,
    output wire                        m_axi_wlast,
    output wire                        m_axi_wvalid,
    input  wire                        m_axi_wready,

    input  wire [AXI_ID_WIDTH-1:0]     m_axi_bid,
    input  wire [1:0]                  m_axi_bresp,
    input  wire                        m_axi_bvalid,
    output wire                        m_axi_bready,

    output wire [AXI_ID_WIDTH-1:0]     m_axi_arid,
    output wire [AXI_ADDR_WIDTH-1:0]   m_axi_araddr,
    output wire [7:0]                  m_axi_arlen,
    output wire [2:0]                  m_axi_arsize,
    output wire [1:0]                  m_axi_arburst,
    output wire                        m_axi_arvalid,
    input  wire                        m_axi_arready,

    input  wire [AXI_ID_WIDTH-1:0]     m_axi_rid,
    input  wire [AXI_DATA_WIDTH-1:0]   m_axi_rdata,
    input  wire [1:0]                  m_axi_rresp,
    input  wire                        m_axi_rlast,
    input  wire                        m_axi_rvalid,
    output wire                        m_axi_rready
);

    // =========================================================
    // Internal wires
    // =========================================================

    // Register file <-> AXI slave
    wire        reg_wr_en;
    wire [5:0]  reg_wr_addr;
    wire [31:0] reg_wr_data;
    wire [5:0]  reg_rd_addr;
    wire [31:0] reg_rd_data;

    // Register file <-> FSM
    wire        start;
    wire        busy;
    wire        done;

    // Register file -> DMA addresses
    wire [63:0] input_a_addr;
    wire [63:0] input_b_addr;
    wire [63:0] output_addr;

    // FSM <-> DMA read engine
    wire        dma_rd_start;
    wire        dma_rd_done;

    // FSM <-> compute engine
    wire        compute_start;
    wire        compute_done;

    // FSM <-> DMA write engine
    wire        dma_wr_done;

    // DMA read -> compute
    wire [AXI_DATA_WIDTH-1:0] dma_data_a;
    wire [AXI_DATA_WIDTH-1:0] dma_data_b;
    wire                      dma_data_valid;

    // Compute -> DMA write
    wire [AXI_DATA_WIDTH-1:0] compute_result;
    wire                      compute_result_valid;

    // FiLM engine
    wire [1:0]  mode;
    wire        mode_film = (mode == 2'd1);
    wire [3:0]  task_id;
    wire [4:0]  num_objects;
    wire        film_done;
    wire [7:0]  film_best_idx;
    wire [7:0]  film_best_logit;
    wire [AXI_DATA_WIDTH-1:0] film_result;
    wire                      film_result_valid;

    // FiLM engine <-> object fetcher
    wire                      fetch_req;
    wire [AXI_ADDR_WIDTH-1:0] fetch_addr;
    wire                      fetch_done;
    wire [AXI_DATA_WIDTH-1:0] fetch_data;
    wire                      fetch_valid;

    // Object fetcher -> AXI master read port (muxed with dma_read_engine)
    wire                      film_axi_rd_start;
    wire [AXI_ADDR_WIDTH-1:0] film_axi_rd_addr;

    // AXI master <-> DMA read engine (read port is shared: in FiLM mode the
    // object fetcher owns it, otherwise the legacy dual-buffer reader does)
    wire                        legacy_axi_rd_start;
    wire [AXI_ADDR_WIDTH-1:0]   legacy_axi_rd_addr;
    wire [AXI_DATA_WIDTH-1:0]   axi_rd_data;
    wire                        axi_rd_data_valid;
    wire                        axi_rd_done;

    wire                        axi_rd_start = mode_film ? film_axi_rd_start
                                                         : legacy_axi_rd_start;
    wire [AXI_ADDR_WIDTH-1:0]   axi_rd_addr  = mode_film ? film_axi_rd_addr
                                                         : legacy_axi_rd_addr;

    // AXI master <-> DMA write engine
    wire                        axi_wr_start;
    wire [AXI_ADDR_WIDTH-1:0]   axi_wr_addr;
    wire [AXI_DATA_WIDTH-1:0]   axi_wr_data;
    wire                        axi_wr_data_valid;
    wire                        axi_wr_data_ready;
    wire                        axi_wr_done;

    // =========================================================
    // Module instantiations
    // =========================================================

    axi_slave #(
        .AXI_ADDR_WIDTH (AXI_ADDR_WIDTH),
        .AXI_DATA_WIDTH (AXI_DATA_WIDTH),
        .AXI_ID_WIDTH   (AXI_ID_WIDTH)
    ) u_axi_slave (
        .clk            (clk),
        .rst_n          (rst_n),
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
        .reg_wr_en      (reg_wr_en),
        .reg_wr_addr    (reg_wr_addr),
        .reg_wr_data    (reg_wr_data),
        .reg_rd_addr    (reg_rd_addr),
        .reg_rd_data    (reg_rd_data)
    );

    register_file u_register_file (
        .clk          (clk),
        .rst_n        (rst_n),
        .wr_en        (reg_wr_en),
        .wr_addr      (reg_wr_addr),
        .wr_data      (reg_wr_data),
        .rd_addr      (reg_rd_addr),
        .rd_data      (reg_rd_data),
        .start        (start),
        .busy         (busy),
        .done         (done),
        .input_a_addr (input_a_addr),
        .input_b_addr (input_b_addr),
        .output_addr  (output_addr),
        .mode         (mode),
        .task_id      (task_id),
        .num_objects  (num_objects),
        .film_best_idx  (film_best_idx),
        .film_best_logit(film_best_logit)
    );

    controller_fsm u_controller_fsm (
        .clk           (clk),
        .rst_n         (rst_n),
        .start         (start),
        .mode_film     (mode_film),
        .busy          (busy),
        .done          (done),
        .dma_rd_start  (dma_rd_start),
        .dma_rd_done   (dma_rd_done),
        .compute_start (compute_start),
        .compute_done  (compute_done),
        .film_done     (film_done),
        .dma_wr_done   (dma_wr_done)
    );

    dma_read_engine #(
        .DATA_WIDTH (AXI_DATA_WIDTH),
        .ADDR_WIDTH (AXI_ADDR_WIDTH),
        .BURST_LEN  (BURST_LEN)
    ) u_dma_read (
        .clk              (clk),
        .rst_n            (rst_n),
        .start            (dma_rd_start),
        .done             (dma_rd_done),
        .stream_trigger   (compute_start),
        .addr_a           (input_a_addr),
        .addr_b           (input_b_addr),
        .axi_rd_start     (legacy_axi_rd_start),
        .axi_rd_addr      (legacy_axi_rd_addr),
        .axi_rd_data      (axi_rd_data),
        .axi_rd_data_valid(axi_rd_data_valid && !mode_film),
        .axi_rd_done      (axi_rd_done && !mode_film),
        .data_a           (dma_data_a),
        .data_b           (dma_data_b),
        .data_valid       (dma_data_valid)
    );

    compute_engine #(
        .DATA_WIDTH (AXI_DATA_WIDTH)
    ) u_compute (
        .clk          (clk),
        .rst_n        (rst_n),
        .start        (compute_start && !mode_film),
        .done         (compute_done),
        .data_a       (dma_data_a),
        .data_b       (dma_data_b),
        .data_valid   (dma_data_valid),
        .result       (compute_result),
        .result_valid (compute_result_valid)
    );

    film_engine #(
        .WROM_FILE  (WROM_FILE),
        .RQROM_FILE (RQROM_FILE),
        .TEMB_FILE  (TEMB_FILE),
        .ADDR_WIDTH (AXI_ADDR_WIDTH)
    ) u_film (
        .clk          (clk),
        .rst_n        (rst_n),
        .start        (compute_start && mode_film),
        .task_id      (task_id),
        .num_objects  (num_objects),
        .obj_base_addr(input_a_addr),
        .busy         (),
        .done         (film_done),
        .fetch_req    (fetch_req),
        .fetch_addr   (fetch_addr),
        .fetch_done   (fetch_done),
        .fetch_data   (fetch_data),
        .fetch_valid  (fetch_valid),
        .result       (film_result),
        .result_valid (film_result_valid),
        .best_idx     (film_best_idx),
        .best_logit   (film_best_logit)
    );

    film_dma_fetch #(
        .ADDR_WIDTH (AXI_ADDR_WIDTH),
        .DATA_WIDTH (AXI_DATA_WIDTH),
        .BURST_LEN  (BURST_LEN)
    ) u_film_fetch (
        .clk              (clk),
        .rst_n            (rst_n),
        .req              (fetch_req),
        .addr             (fetch_addr),
        .done             (fetch_done),
        .axi_rd_start     (film_axi_rd_start),
        .axi_rd_addr      (film_axi_rd_addr),
        .axi_rd_data      (axi_rd_data),
        .axi_rd_data_valid(axi_rd_data_valid && mode_film),
        .axi_rd_done      (axi_rd_done && mode_film),
        .data             (fetch_data),
        .valid            (fetch_valid)
    );

    dma_write_engine #(
        .DATA_WIDTH (AXI_DATA_WIDTH),
        .ADDR_WIDTH (AXI_ADDR_WIDTH),
        .BURST_LEN  (BURST_LEN)
    ) u_dma_write (
        .clk              (clk),
        .rst_n            (rst_n),
        .done             (dma_wr_done),
        .addr_out         (output_addr),
        .result           (mode_film ? film_result : compute_result),
        .result_valid     (mode_film ? film_result_valid : compute_result_valid),
        .axi_wr_start     (axi_wr_start),
        .axi_wr_addr      (axi_wr_addr),
        .axi_wr_data      (axi_wr_data),
        .axi_wr_data_valid(axi_wr_data_valid),
        .axi_wr_data_ready(axi_wr_data_ready),
        .axi_wr_done      (axi_wr_done)
    );

    axi_master #(
        .AXI_ADDR_WIDTH (AXI_ADDR_WIDTH),
        .AXI_DATA_WIDTH (AXI_DATA_WIDTH),
        .AXI_ID_WIDTH   (AXI_ID_WIDTH),
        .BURST_LEN      (BURST_LEN)
    ) u_axi_master (
        .clk            (clk),
        .rst_n          (rst_n),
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
        .m_axi_rready   (m_axi_rready),
        .rd_start       (axi_rd_start),
        .rd_addr        (axi_rd_addr),
        .rd_data        (axi_rd_data),
        .rd_data_valid  (axi_rd_data_valid),
        .rd_done        (axi_rd_done),
        .wr_start       (axi_wr_start),
        .wr_addr        (axi_wr_addr),
        .wr_data        (axi_wr_data),
        .wr_data_valid  (axi_wr_data_valid),
        .wr_data_ready  (axi_wr_data_ready),
        .wr_done        (axi_wr_done)
    );

endmodule
