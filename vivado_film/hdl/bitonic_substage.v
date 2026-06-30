`timescale 1ns / 1ps
//============================================================================
// bitonic_substage
//----------------------------------------------------------------------------
// One combinational compare-exchange layer of a bitonic sorting network.
//
// Each element is a W-bit packed word {score, index} so that a plain
// magnitude compare of the whole word orders by score first (ties broken by
// index). For partner l = i ^ J (acting only on the lower index of each
// pair), the segment direction is ascending when (i & K) == 0.
//
// Building block for bitonic_sort16 -> hardware NMS (DVCon Optimisation 9).
//============================================================================
module bitonic_substage #(
    parameter N = 16,
    parameter W = 20,
    parameter K = 2,
    parameter J = 1
) (
    input  wire [N*W-1:0] in_flat,
    output wire [N*W-1:0] out_flat
);

    wire [W-1:0] a [0:N-1];
    wire [W-1:0] o [0:N-1];

    genvar gi;
    generate
        // Unpack
        for (gi = 0; gi < N; gi = gi + 1) begin : g_in
            assign a[gi] = in_flat[gi*W +: W];
        end

        // Compare-exchange (driven by the lower index of each pair)
        for (gi = 0; gi < N; gi = gi + 1) begin : g_ce
            localparam integer L = gi ^ J;
            if (L > gi) begin : g_lo
                localparam ASC = ((gi & K) == 0);   // ascending segment?
                wire do_swap = ASC ? (a[gi] > a[L]) : (a[gi] < a[L]);
                assign o[gi] = do_swap ? a[L]  : a[gi];
                assign o[L]  = do_swap ? a[gi] : a[L];
            end
        end

        // Pack
        for (gi = 0; gi < N; gi = gi + 1) begin : g_out
            assign out_flat[gi*W +: W] = o[gi];
        end
    endgenerate

endmodule
