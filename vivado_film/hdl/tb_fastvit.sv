`timescale 1ns / 1ps

// Testbench for the standalone FastViT INT8 GEMM engine.
//
// Drives the REAL pretrained weights of MobileCLIP-S1's stage-3 attention
// projection (512 -> 512) with an INT8 stimulus vector and checks the output
// bit-exactly against the NumPy integer golden model produced by
// export_fastvit_hw.py. Unlike the earlier placeholder testbench, the golden
// data here is the result of an actual 512x512 INT8 GEMM with bias and
// fixed-point requantisation — not a copy of the input.

module tb_fastvit;

    localparam FILM_HW = "../python/film_hw/";
    localparam CLK_PERIOD = 20;   // 50 MHz, same as the VEGA SoC target

    reg clk, rst_n;
    reg         in_valid;
    reg [127:0] in_row;
    wire        busy, out_valid, done;
    wire [127:0] out_row;

    fastvit_mac_wrapper #(
        .WROM_FILE ({FILM_HW, "fastvit_weights_rom.hex"}),
        .RQROM_FILE({FILM_HW, "fastvit_requant_rom.hex"})
    ) uut (
        .clk      (clk),
        .rst_n    (rst_n),
        .in_valid (in_valid),
        .in_row   (in_row),
        .busy     (busy),
        .out_valid(out_valid),
        .out_row  (out_row),
        .done     (done)
    );

    reg [127:0] stimulus [0:31];   // 512 INT8 = 32 rows
    reg [127:0] golden   [0:31];   // 512 INT8 = 32 rows
    reg [127:0] captured [0:31];

    integer i, j, errors, out_cnt;
    integer start_time, end_time;

    initial begin
        $readmemh({FILM_HW, "fastvit_stimulus.hex"}, stimulus);
        $readmemh({FILM_HW, "fastvit_golden.hex"},   golden);
    end

    initial clk = 0;
    always #(CLK_PERIOD/2) clk = ~clk;

    // capture output rows
    always @(posedge clk) begin
        if (out_valid) begin
            captured[out_cnt] <= out_row;
            out_cnt = out_cnt + 1;
        end
    end

    initial begin
        $display("=========================================================");
        $display("  FastViT INT8 GEMM engine (real MobileCLIP-S1 weights)");
        $display("  Layer: visual.trunk.stages.3.blocks.0.token_mixer.proj");
        $display("  512 x 512 INT8 GEMM, 256 MACs/cycle @ 50 MHz");
        $display("=========================================================");

        rst_n    = 0;
        in_valid = 0;
        in_row   = 0;
        out_cnt  = 0;

        repeat (5) @(posedge clk);
        rst_n = 1;
        repeat (2) @(posedge clk);

        // stream the 512-element input vector, 16 bytes per cycle
        start_time = $time;
        for (i = 0; i < 32; i = i + 1) begin
            @(posedge clk);
            in_valid <= 1'b1;
            in_row   <= stimulus[i];
        end
        @(posedge clk);
        in_valid <= 1'b0;

        wait (done);
        end_time = $time;
        @(posedge clk);

        errors = 0;
        for (i = 0; i < 32; i = i + 1) begin
            if (captured[i] !== golden[i]) begin
                errors = errors + 1;
                $display("  MISMATCH row %0d: got=%032h exp=%032h",
                         i, captured[i], golden[i]);
            end
        end

        $display("\n  Latency (load + GEMM + requant): %0d cycles (%0d ns)",
                 (end_time - start_time) / CLK_PERIOD, end_time - start_time);
        $display("  Throughput: 262,144 MACs in %0d cycles = %0d MACs/cycle avg",
                 (end_time - start_time) / CLK_PERIOD,
                 262144 / ((end_time - start_time) / CLK_PERIOD));
        if (errors == 0)
            $display("\n  RESULT: PASS — all 512 outputs bit-exact vs NumPy INT8 golden model");
        else
            $display("\n  RESULT: FAIL — %0d of 32 output rows mismatched", errors);

        $finish;
    end

    initial begin
        #200000;
        $display("ERROR: timeout");
        $finish;
    end

endmodule
