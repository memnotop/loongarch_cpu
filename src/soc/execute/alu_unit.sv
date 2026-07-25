`timescale 1ns / 1ps

module alu_unit (
    input  newcore_types::alu_op_e alu_i,
    input  logic [31:0]            lhs_i,
    input  logic [31:0]            rhs_i,
    output logic [31:0]            result_o
);
    import newcore_types::*;

    always_comb begin
        unique case (alu_i)
            ALU_ADD:  result_o = lhs_i + rhs_i;
            ALU_SUB:  result_o = lhs_i - rhs_i;
            ALU_AND:  result_o = lhs_i & rhs_i;
            ALU_OR:   result_o = lhs_i | rhs_i;
            ALU_XOR:  result_o = lhs_i ^ rhs_i;
            ALU_NOR:  result_o = ~(lhs_i | rhs_i);
            ALU_SLT:  result_o = ($signed(lhs_i) < $signed(rhs_i)) ? 32'd1 : 32'd0;
            ALU_SLTU: result_o = (lhs_i < rhs_i) ? 32'd1 : 32'd0;
            ALU_SLL:  result_o = lhs_i << rhs_i[4:0];
            ALU_SRL:  result_o = lhs_i >> rhs_i[4:0];
            ALU_SRA:  result_o = $signed(lhs_i) >>> rhs_i[4:0];
            ALU_LUI:  result_o = rhs_i;
            ALU_PASS: result_o = rhs_i;
            default:  result_o = lhs_i + rhs_i;
        endcase
    end
endmodule
