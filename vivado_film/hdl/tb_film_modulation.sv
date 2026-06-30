`timescale 1ns / 1ps
//============================================================================
// tb_film_modulation - self-checking testbench for film_modulation_pow2
//
// Drives known lanes and checks y == (x << g) + b  (or x >>> -g for g<0)
// against a behavioural golden computed in the testbench.
//============================================================================
module tb_film_modulation;

    localparam LANES = 16;

    reg                 clk, rst_n, valid_in;
    reg  [LANES*8-1:0]  x_flat;
    reg  [LANES*4-1:0]  gsh_flat;
    reg  [LANES*8-1:0]  beta_flat;
    wire                valid_out;
    wire [LANES*16-1:0] y_flat;

    integer i, errors;
    reg signed [7:0]  x_i, b_i;
    reg signed [3:0]  g_i;
    reg signed [15:0] gold;

    film_modulation_pow2 #(.LANES(LANES)) dut (
        .clk(clk), .rst_n(rst_n), .valid_in(valid_in),
        .x_flat(x_flat), .gsh_flat(gsh_flat), .beta_flat(beta_flat),
        .valid_out(valid_out), .y_flat(y_flat)
    );

    always #5 clk = ~clk;

    initial begin
        clk = 0; rst_n = 0; valid_in = 0;
        // Build deterministic per-lane stimulus
        for (i = 0; i < LANES; i = i + 1) begin
            x_i = i - 6;                 // mix of +/-
            g_i = (i % 5) - 2;           // exponents -2..+2 (incl right shifts)
            b_i = (i * 3) - 10;
            x_flat   [i*8 +: 8] = x_i;
            gsh_flat [i*4 +: 4] = g_i;
            beta_flat[i*8 +: 8] = b_i;
        end

        #20 rst_n = 1;
        @(negedge clk) valid_in = 1;
        @(negedge clk) valid_in = 0;

        // y registers one cycle after valid_in
        @(posedge clk);
        @(posedge clk);

        errors = 0;
        for (i = 0; i < LANES; i = i + 1) begin
            x_i = i - 6;
            g_i = (i % 5) - 2;
            b_i = (i * 3) - 10;
            if (g_i < 0) gold = ($signed({{8{x_i[7]}}, x_i}) >>> (-g_i)) + b_i;
            else         gold = ($signed({{8{x_i[7]}}, x_i}) <<<   g_i ) + b_i;

            if ($signed(y_flat[i*16 +: 16]) !== gold) begin
                errors = errors + 1;
                if (errors <= 4)
                    $display("  [X] lane %0d: x=%0d g=%0d b=%0d expected %0d got %0d",
                             i, x_i, g_i, b_i, gold, $signed(y_flat[i*16 +: 16]));
            end
        end

        $display("\n========================================");
        $display("FiLM POWER-OF-2 MODULATION TEST (%0d lanes)", LANES);
        if (errors == 0)
            $display("  Result: [PASS] all lanes match  y = (x<<g)+b  (0 DSP).");
        else
            $display("  Result: [FAIL] %0d / %0d lanes mismatched.", errors, LANES);
        $display("========================================\n");
        $finish;
    end

endmodule
