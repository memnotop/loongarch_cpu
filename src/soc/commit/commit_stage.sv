`timescale 1ns / 1ps

module commit_stage (
    input  newcore_types::wb_t wb0_i,
    input  newcore_types::wb_t wb1_i,
    output logic               rf_we0_o,
    output logic [4:0]         rf_waddr0_o,
    output logic [31:0]        rf_wdata0_o,
    output logic               rf_we1_o,
    output logic [4:0]         rf_waddr1_o,
    output logic [31:0]        rf_wdata1_o,
    output logic               flush_o,
    output logic [31:0]        flush_pc_o
);
    assign rf_we0_o = wb0_i.valid && wb0_i.rd_we && (wb0_i.rd != 5'd0);
    assign rf_waddr0_o = wb0_i.rd;
    assign rf_wdata0_o = wb0_i.data;

    assign rf_we1_o = wb1_i.valid && wb1_i.rd_we && (wb1_i.rd != 5'd0) &&
                      !(rf_we0_o && (wb0_i.rd == wb1_i.rd));
    assign rf_waddr1_o = wb1_i.rd;
    assign rf_wdata1_o = wb1_i.data;

    wire wb0_mispredict = wb0_i.valid && wb0_i.is_branch &&
                          ((wb0_i.branch_taken != wb0_i.predicted_taken) ||
                           (wb0_i.branch_taken && (wb0_i.branch_target != wb0_i.predicted_target)));
    wire wb1_mispredict = wb1_i.valid && wb1_i.is_branch &&
                          ((wb1_i.branch_taken != wb1_i.predicted_taken) ||
                           (wb1_i.branch_taken && (wb1_i.branch_target != wb1_i.predicted_target)));

    assign flush_o = wb0_mispredict || wb1_mispredict;
    assign flush_pc_o = wb0_mispredict ? (wb0_i.branch_taken ? wb0_i.branch_target : (wb0_i.pc + 32'd4)) :
                        wb1_mispredict ? (wb1_i.branch_taken ? wb1_i.branch_target : (wb1_i.pc + 32'd4)) :
                        32'b0;
endmodule
