`timescale 1ns / 1ps

// 16-entry bitonic sorting network for hardware top-K object selection.
//
// Sorts 16 {logit, index} pairs in descending rank order in exactly 10 clock
// cycles (the 10 compare-exchange layers of Batcher's network for n=16),
// applying one full layer of 8 parallel compare-exchanges per cycle.
//
// Rank key: {logit ^ 0x80, ~index} — XOR-ing the sign bit turns the signed
// logit into an unsigned magnitude-ordered field, and the inverted index
// breaks ties in favour of the LOWER object index. This makes the result a
// unique total order that export_film_hw.py reproduces with np.lexsort.

module bitonic_sorter16 (
    input  wire         clk,
    input  wire         rst_n,

    input  wire         in_valid,             // pulse: load and start sorting
    input  wire [127:0] logits_in,            // 16 x signed INT8, index i at [i*8 +: 8]

    output reg          out_valid,            // pulse: sort complete
    output reg  [63:0]  sorted_idx,           // nibble s = object index of rank s (rank 0 best)
    output reg  [7:0]   best_idx,
    output reg  [7:0]   best_logit
);

    // key = {ulogit[7:0], ~idx[3:0]} — larger key sorts earlier
    reg [11:0] arr [0:15];
    reg [3:0]  layer;          // 0..9
    reg        running;

    // (k, j) parameters of the 10 bitonic layers
    reg [4:0] k_of_layer, j_of_layer;
    always @(*) begin
        case (layer)
            4'd0: begin k_of_layer = 5'd2;  j_of_layer = 5'd1; end
            4'd1: begin k_of_layer = 5'd4;  j_of_layer = 5'd2; end
            4'd2: begin k_of_layer = 5'd4;  j_of_layer = 5'd1; end
            4'd3: begin k_of_layer = 5'd8;  j_of_layer = 5'd4; end
            4'd4: begin k_of_layer = 5'd8;  j_of_layer = 5'd2; end
            4'd5: begin k_of_layer = 5'd8;  j_of_layer = 5'd1; end
            4'd6: begin k_of_layer = 5'd16; j_of_layer = 5'd8; end
            4'd7: begin k_of_layer = 5'd16; j_of_layer = 5'd4; end
            4'd8: begin k_of_layer = 5'd16; j_of_layer = 5'd2; end
            default: begin k_of_layer = 5'd16; j_of_layer = 5'd1; end
        endcase
    end

    // One compare-exchange layer, applied to all 16 entries in parallel.
    // Descending sort: partner pairs ordered so the larger key moves toward
    // the lower position when (i & k) == 0, the smaller when (i & k) != 0.
    reg [11:0] nxt [0:15];
    integer i, l;
    reg dir_desc, swap;
    always @(*) begin
        for (i = 0; i < 16; i = i + 1)
            nxt[i] = arr[i];
        for (i = 0; i < 16; i = i + 1) begin
            l = i ^ j_of_layer;
            if (l > i) begin
                dir_desc = ((i & k_of_layer) == 0);
                swap = dir_desc ? (arr[i] < arr[l]) : (arr[i] > arr[l]);
                if (swap) begin
                    nxt[i] = arr[l];
                    nxt[l] = arr[i];
                end
            end
        end
    end

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            running    <= 1'b0;
            layer      <= 4'd0;
            out_valid  <= 1'b0;
            sorted_idx <= 64'd0;
            best_idx   <= 8'd0;
            best_logit <= 8'd0;
            for (i = 0; i < 16; i = i + 1)
                arr[i] <= 12'd0;
        end else begin
            out_valid <= 1'b0;

            if (in_valid && !running) begin
                for (i = 0; i < 16; i = i + 1)
                    arr[i] <= {logits_in[i*8 +: 8] ^ 8'h80, ~i[3:0]};
                layer   <= 4'd0;
                running <= 1'b1;
            end else if (running) begin
                for (i = 0; i < 16; i = i + 1)
                    arr[i] <= nxt[i];
                if (layer == 4'd9) begin
                    running   <= 1'b0;
                    out_valid <= 1'b1;
                    for (i = 0; i < 16; i = i + 1)
                        sorted_idx[i*4 +: 4] <= ~nxt[i][3:0];
                    best_idx   <= {4'd0, ~nxt[0][3:0]};
                    best_logit <= nxt[0][11:4] ^ 8'h80;
                end else begin
                    layer <= layer + 4'd1;
                end
            end
        end
    end

endmodule
