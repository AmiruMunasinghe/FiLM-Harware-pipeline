`timescale 1ns / 1ps
//============================================================================
// tb_bitonic_sort - self-checking testbench for bitonic_sort16
//
// Feeds 16 packed {score[15:0], index[3:0]} words and verifies the output is
// sorted ASCENDING by score and that element 15 carries the maximum score
// (the NMS top-1 winner).
//============================================================================
module tb_bitonic_sort;

    localparam W = 20;
    localparam N = 16;

    reg               clk, rst_n, valid_in;
    reg  [N*W-1:0]    in_flat;
    wire              valid_out;
    wire [N*W-1:0]    sorted_flat;

    integer i, errors;
    reg [15:0] sc;
    reg [15:0] scores [0:N-1];

    bitonic_sort16 #(.W(W)) dut (
        .clk(clk), .rst_n(rst_n), .valid_in(valid_in),
        .in_flat(in_flat), .valid_out(valid_out), .sorted_flat(sorted_flat)
    );

    always #5 clk = ~clk;

    // Pseudo-random but deterministic scores
    initial begin
        scores[0]=16'd4123; scores[1]=16'd55;   scores[2]=16'd9001; scores[3]=16'd230;
        scores[4]=16'd771;  scores[5]=16'd60000;scores[6]=16'd12;   scores[7]=16'd33000;
        scores[8]=16'd128;  scores[9]=16'd4500; scores[10]=16'd4499;scores[11]=16'd20000;
        scores[12]=16'd7;   scores[13]=16'd65535;scores[14]=16'd1;  scores[15]=16'd888;
    end

    initial begin
        clk = 0; rst_n = 0; valid_in = 0; in_flat = 0;
        #20 rst_n = 1;

        @(negedge clk);
        for (i = 0; i < N; i = i + 1)
            in_flat[i*W +: W] = {scores[i], i[3:0]};
        valid_in = 1;
        @(negedge clk) valid_in = 0;

        // Wait for the pipeline to produce a result
        wait (valid_out == 1'b1);
        @(posedge clk);   // sample after the edge that asserted valid_out

        errors = 0;
        // Check ascending order
        for (i = 0; i < N-1; i = i + 1) begin
            if (sorted_flat[(i+1)*W+4 +: 16] < sorted_flat[i*W+4 +: 16]) begin
                errors = errors + 1;
                if (errors <= 4)
                    $display("  [X] order violated at %0d: %0d then %0d", i,
                             sorted_flat[i*W+4 +: 16], sorted_flat[(i+1)*W+4 +: 16]);
            end
        end
        // Check top-1 (element N-1) is the global max
        if (sorted_flat[(N-1)*W+4 +: 16] !== 16'd65535) begin
            errors = errors + 1;
            $display("  [X] top-1 wrong: got %0d expected 65535",
                     sorted_flat[(N-1)*W+4 +: 16]);
        end

        $display("\n========================================");
        $display("BITONIC NMS SORT TEST (%0d boxes, 10-layer net)", N);
        if (errors == 0)
            $display("  Result: [PASS] ascending sort + correct top-1 winner.");
        else
            $display("  Result: [FAIL] %0d checks failed.", errors);
        $display("========================================\n");
        $finish;
    end

    initial begin
        #5000;
        $display("TIMEOUT: bitonic test did not finish.");
        $finish;
    end

endmodule
