	imescale 1ns / 1ps

module tb_film;

    reg clk;
    reg rst_n;
    reg valid_in;
    reg signed [7:0] data_in [0:511];
    wire valid_out;
    wire signed [7:0] data_out [0:255];

    film_mlp #(
        .IN_DIM(512),
        .OUT_DIM(256)
    ) uut (
        .clk(clk),
        .rst_n(rst_n),
        .valid_in(valid_in),
        // Need to flatten for strict verilog if not using SystemVerilog, but using SV array syntax here
        .data_in(data_in),
        .valid_out(valid_out),
        .data_out(data_out)
    );

    initial begin
        clk = 0;
        forever #5 clk = ~clk;
    end

    initial begin
        rst_n = 0;
        valid_in = 0;
        
        #20 rst_n = 1;
        #10 valid_in = 1;
        
        #100;
        \("Simulation completed successfully.");
        \;
    end

endmodule
