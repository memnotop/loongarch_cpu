`timescale 1ns / 1ps

module dual_branch_predictor #(
    parameter integer BTB_INDEX_BITS = 4,
    parameter integer HISTORY_BITS = 6
) (
    input  logic                    clk,
    input  logic                    rstn,
    input  logic [31:0]             pc0_i,
    input  logic [31:0]             pc1_i,
    output logic                    taken0_o,
    output logic [31:0]             target0_o,
    output logic                    taken1_o,
    output logic [31:0]             target1_o,
    output logic [HISTORY_BITS-1:0] history_o,
    input  logic                    update_valid_i,
    input  logic [31:0]             update_pc_i,
    input  logic [HISTORY_BITS-1:0] update_history_i,
    input  logic                    update_taken_i,
    input  logic [31:0]             update_target_i
);
    localparam integer BTB_ENTRIES = 1 << BTB_INDEX_BITS;
    localparam integer BTB_TAG_BITS = 32 - BTB_INDEX_BITS - 2;
    localparam integer PHT_ENTRIES = 1 << HISTORY_BITS;

    logic                      btb_valid_q [BTB_ENTRIES-1:0];
    (* ram_style = "distributed" *)
    logic [BTB_TAG_BITS-1:0]   btb_tag0_q [BTB_ENTRIES-1:0];
    (* ram_style = "distributed" *)
    logic [BTB_TAG_BITS-1:0]   btb_tag1_q [BTB_ENTRIES-1:0];
    (* ram_style = "distributed" *)
    logic [31:0]               btb_target0_q [BTB_ENTRIES-1:0];
    (* ram_style = "distributed" *)
    logic [31:0]               btb_target1_q [BTB_ENTRIES-1:0];
    logic [1:0]                pht_q [PHT_ENTRIES-1:0];
    logic [HISTORY_BITS-1:0]   history_q;
    logic [BTB_INDEX_BITS-1:0] btb_idx0;
    logic [BTB_INDEX_BITS-1:0] btb_idx1;
    logic [BTB_INDEX_BITS-1:0] update_btb_idx;
    logic [HISTORY_BITS-1:0]   pht_idx0;
    logic [HISTORY_BITS-1:0]   pht_idx1;
    logic [HISTORY_BITS-1:0]   update_pht_idx;
    integer i;

    assign btb_idx0 = pc0_i[BTB_INDEX_BITS+1:2];
    assign btb_idx1 = pc1_i[BTB_INDEX_BITS+1:2];
    assign update_btb_idx = update_pc_i[BTB_INDEX_BITS+1:2];
    assign pht_idx0 = pc0_i[HISTORY_BITS+1:2] ^ history_q;
    assign pht_idx1 = pc1_i[HISTORY_BITS+1:2] ^ history_q;
    assign update_pht_idx = update_pc_i[HISTORY_BITS+1:2] ^ update_history_i;
    assign history_o = history_q;

    assign taken0_o = btb_valid_q[btb_idx0] &&
                      (btb_tag0_q[btb_idx0] ==
                       pc0_i[31:BTB_INDEX_BITS+2]) &&
                      pht_q[pht_idx0][1];
    assign target0_o = btb_target0_q[btb_idx0];
    assign taken1_o = btb_valid_q[btb_idx1] &&
                      (btb_tag1_q[btb_idx1] ==
                       pc1_i[31:BTB_INDEX_BITS+2]) &&
                      pht_q[pht_idx1][1];
    assign target1_o = btb_target1_q[btb_idx1];

    always_ff @(posedge clk) begin
        if (!rstn) begin
            history_q <= '0;
            for (i = 0; i < BTB_ENTRIES; i = i + 1) begin
                btb_valid_q[i] <= 1'b0;
            end
            for (i = 0; i < PHT_ENTRIES; i = i + 1) begin
                pht_q[i] <= 2'b01;
            end
        end else if (update_valid_i) begin
            btb_valid_q[update_btb_idx] <= 1'b1;
            btb_tag0_q[update_btb_idx] <=
                update_pc_i[31:BTB_INDEX_BITS+2];
            btb_tag1_q[update_btb_idx] <=
                update_pc_i[31:BTB_INDEX_BITS+2];
            btb_target0_q[update_btb_idx] <= update_target_i;
            btb_target1_q[update_btb_idx] <= update_target_i;
            if (update_taken_i && (pht_q[update_pht_idx] != 2'b11)) begin
                pht_q[update_pht_idx] <= pht_q[update_pht_idx] + 1'b1;
            end else if (!update_taken_i && (pht_q[update_pht_idx] != 2'b00)) begin
                pht_q[update_pht_idx] <= pht_q[update_pht_idx] - 1'b1;
            end
            history_q <= {history_q[HISTORY_BITS-2:0], update_taken_i};
        end
    end
endmodule
