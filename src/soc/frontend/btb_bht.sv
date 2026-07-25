`timescale 1ns / 1ps

module btb_bht #(
    parameter integer INDEX_BITS = 5
) (
    input  logic        clk,
    input  logic        rstn,
    input  logic [31:0] pc_i,
    output logic        predict_taken_o,
    output logic [31:0] predict_target_o,
    input  logic        update_valid_i,
    input  logic [31:0] update_pc_i,
    input  logic        update_taken_i,
    input  logic [31:0] update_target_i
);
    localparam integer ENTRIES = 1 << INDEX_BITS;

    logic        valid_q [ENTRIES-1:0];
    logic [31:0] tag_q [ENTRIES-1:0];
    logic [31:0] target_q [ENTRIES-1:0];
    logic [1:0]  ctr_q [ENTRIES-1:0];
    logic [INDEX_BITS-1:0] pred_idx;
    logic [INDEX_BITS-1:0] upd_idx;
    integer i;

    assign pred_idx = pc_i[INDEX_BITS+1:2];
    assign upd_idx = update_pc_i[INDEX_BITS+1:2];

    always_ff @(posedge clk) begin
        if (!rstn) begin
            for (i = 0; i < ENTRIES; i = i + 1) begin
                valid_q[i] <= 1'b0;
                tag_q[i] <= 32'b0;
                target_q[i] <= 32'b0;
                ctr_q[i] <= 2'b01;
            end
        end else if (update_valid_i) begin
            valid_q[upd_idx] <= 1'b1;
            tag_q[upd_idx] <= update_pc_i;
            target_q[upd_idx] <= update_target_i;
            if (update_taken_i && (ctr_q[upd_idx] != 2'b11)) begin
                ctr_q[upd_idx] <= ctr_q[upd_idx] + 1'b1;
            end else if (!update_taken_i && (ctr_q[upd_idx] != 2'b00)) begin
                ctr_q[upd_idx] <= ctr_q[upd_idx] - 1'b1;
            end
        end
    end

    assign predict_taken_o = valid_q[pred_idx] && (tag_q[pred_idx] == pc_i) && ctr_q[pred_idx][1];
    assign predict_target_o = predict_taken_o ? target_q[pred_idx] : (pc_i + 32'd8);
endmodule
