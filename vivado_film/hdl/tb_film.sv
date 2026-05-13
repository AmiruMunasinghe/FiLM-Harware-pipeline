`timescale 1ns / 1ps

module tb_film;

    reg clk;
    reg rst_n;
    reg valid_in;
    reg [512*8-1:0] data_in;
    wire valid_out;
    wire [256*8-1:0] data_out;

    // Weight and IO BRAM blocks
    reg [7:0] gamma_weight_bram [0:256*512-1];
    reg [7:0] beta_weight_bram  [0:256*512-1];
    reg [7:0] scorer_weight_bram [0:256*512-1];
    
    reg [7:0] stimulus_mem [0:511];
    reg [7:0] golden_out_mem [0:255];

    film_mlp #(
        .IN_DIM(512),
        .OUT_DIM(256)
    ) uut (
        .clk(clk),
        .rst_n(rst_n),
        .valid_in(valid_in),
        .data_in(data_in),
        .valid_out(valid_out),
        .data_out(data_out)
    );

    // Benchmarking Timers
    integer start_time = 0;
    integer end_time = 0;
    integer latency_cycles = 0;
    integer errors = 0;
    integer i;

    initial begin
        $readmemh("../python/hardware_weights/gen_gamma_net_0_weight_int8.hex", gamma_weight_bram);
        $readmemh("../python/hardware_weights/gen_beta_net_0_weight_int8.hex", beta_weight_bram);
        $readmemh("../python/hardware_weights/scorer_0_weight_int8.hex", scorer_weight_bram);
        
        $readmemh("../python/hardware_weights/stimulus_in.hex", stimulus_mem);
        $readmemh("../python/hardware_weights/golden_out.hex", golden_out_mem);
    end

    initial begin
        clk = 0;
        forever #5 clk = ~clk; // 10ns Clock Period (100 MHz)
    end

    initial begin
        rst_n = 0;
        valid_in = 0;
        data_in = 0;
        
        #20 rst_n = 1;
        
        // Load stimulus vectors into standard wide data_in port
        for (i = 0; i < 512; i = i + 1) begin
            data_in[i*8 +: 8] = stimulus_mem[i];
        end

        #10;
        valid_in = 1;
        start_time = $time;
        
        #10 valid_in = 0; // Pulse input validity
    end

    // Autonomous Latency and Accuracy Validator
    always @(posedge clk) begin
        if (valid_out) begin
            end_time = $time;
            latency_cycles = (end_time - start_time) / 10;
            
            $display("\n========================================");
            $display("RTL BENCHMARK RESULTS:");
            $display("========================================");
            $display("LATENCY MEASUREMENT:");
            $display("  Target Frequency: 100 MHz");
            $display("  Pipeline Latency: %0d clock cycles", latency_cycles);
            $display("  Absolute Latency: %0d ns", (end_time - start_time));
            
            // Compare each element with PyTorch Golden Vectors
            errors = 0;
            for (i = 0; i < 256; i = i + 1) begin
                if (data_out[i*8 +: 8] !== golden_out_mem[i]) begin
                    errors = errors + 1;
                    if (errors < 5) // Only print first few to avoid spam
                        $display("  [X] ERROR at element %0d: expected %h, got %h", i, golden_out_mem[i], data_out[i*8 +: 8]);
                end
            end
            
            $display("\nACCURACY MEASUREMENT:");
            if (errors == 0)
                $display("  Result: [PASS] 100%% exact match with PyTorch INT8 vectors.");
            else
                $display("  Result: [FAIL] %0d tensor elements completely mismatched.", errors);
            $display("========================================\n");
            
            #10 $finish;
        end
    end

    initial begin
        #1000;
        $display("Simulation Timeout: valid_out was never asserted.");
        $finish;
    end

endmodule
