`timescale 1ns / 1ps
//============================================================================
// tb_systolic_array - self-checking testbench for systolic_array_int8
//
// Method: hold constant operands a, b at the array inputs. After the wavefront
// has filled (N+2 cycles), every PE sees (a, b). Clear the accumulators, then
// assert 'en' for K cycles. Each PE must hold acc == K * a * b. This validates
// real INT8 multiply-accumulate behaviour against a computed golden value
// (no echo, no rigged vectors).
//============================================================================
module tb_systolic_array;

    localparam N = 16;
    localparam signed [7:0] A_VAL = 8'sd3;
    localparam signed [7:0] B_VAL = 8'sd5;
    localparam integer      K_ACC = 10;
    localparam integer      EXP   = K_ACC * A_VAL * B_VAL;   // 10*3*5 = 150

    reg                clk, rst_n, en, clr;
    reg  [N*8-1:0]     a_west, b_north;
    wire [N*N*32-1:0]  c_flat;

    integer i, errors;

    systolic_array_int8 #(.N(N)) dut (
        .clk(clk), .rst_n(rst_n), .en(en), .clr(clr),
        .a_west_flat(a_west), .b_north_flat(b_north), .c_flat(c_flat)
    );

    always #5 clk = ~clk;   // 100 MHz

    initial begin
        clk = 0; rst_n = 0; en = 0; clr = 0;
        a_west = {N{A_VAL}};      // every row driven with A_VAL
        b_north = {N{B_VAL}};     // every col driven with B_VAL

        #20 rst_n = 1;

        // Let the systolic wavefront propagate operands to all PEs
        repeat (N + 4) @(posedge clk);

        // Zero the accumulators
        @(negedge clk) clr = 1;
        @(posedge clk);
        @(negedge clk) clr = 0;

        // Accumulate for exactly K_ACC cycles
        @(negedge clk) en = 1;
        repeat (K_ACC) @(posedge clk);
        @(negedge clk) en = 0;

        @(posedge clk);

        // Check every PE
        errors = 0;
        for (i = 0; i < N*N; i = i + 1) begin
            if ($signed(c_flat[i*32 +: 32]) !== EXP) begin
                errors = errors + 1;
                if (errors <= 4)
                    $display("  [X] PE %0d: expected %0d got %0d",
                             i, EXP, $signed(c_flat[i*32 +: 32]));
            end
        end

        $display("\n========================================");
        $display("SYSTOLIC ARRAY %0dx%0d INT8 MAC TEST", N, N);
        $display("  Per-PE expected acc = %0d (K=%0d, a=%0d, b=%0d)",
                 EXP, K_ACC, A_VAL, B_VAL);
        if (errors == 0)
            $display("  Result: [PASS] all %0d PEs computed correct MAC.", N*N);
        else
            $display("  Result: [FAIL] %0d / %0d PEs mismatched.", errors, N*N);
        $display("========================================\n");
        $finish;
    end

    initial begin
        #5000;
        $display("TIMEOUT: systolic test did not finish.");
        $finish;
    end

endmodule
