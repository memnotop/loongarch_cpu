`timescale 1ns / 1ps

module la32_decoder (
    input  logic                       valid_i,
    input  logic [31:0]                pc_i,
    input  logic [31:0]                inst_i,
    input  logic                       predicted_taken_i,
    input  logic [31:0]                predicted_target_i,
    input  logic [5:0]                 predicted_history_i,
    output newcore_types::uop_t        uop_o
);
    import newcore_types::*;

    logic [5:0] op_31_26;
    logic [6:0] op_31_25;
    logic [9:0] op_31_22;
    logic [16:0] op_31_15;
    logic        is_cpucfg;
    logic        is_csr;
    logic        is_cacop;
    logic        is_tlb_nop;

    assign op_31_26 = inst_i[31:26];
    assign op_31_25 = inst_i[31:25];
    assign op_31_22 = inst_i[31:22];
    assign op_31_15 = inst_i[31:15];
    assign is_cpucfg = (op_31_26 == 6'b000000) &&
                       (inst_i[25:15] == 11'b0) &&
                       (inst_i[14:10] == 5'h1b);
    assign is_csr = (op_31_26 == 6'b000001) && (inst_i[25:24] == 2'b00);
    assign is_cacop = (op_31_26 == 6'b000001) && (inst_i[25:22] == 4'h8);
    assign is_tlb_nop = (op_31_26 == 6'b000001) && (inst_i[25:22] == 4'h9);

    function automatic logic [31:0] sext12(input logic [11:0] value);
        sext12 = {{20{value[11]}}, value};
    endfunction

    function automatic logic [31:0] zext12(input logic [11:0] value);
        zext12 = {20'b0, value};
    endfunction

    function automatic logic [31:0] branch16_imm(input logic [31:0] inst);
        branch16_imm = {{14{inst[25]}}, inst[25:10], 2'b00};
    endfunction

    function automatic logic [31:0] branch26_imm(input logic [31:0] inst);
        branch26_imm = {{4{inst[9]}}, inst[9:0], inst[25:10], 2'b00};
    endfunction

    always_comb begin
        uop_o = '0;
        uop_o.valid = valid_i;
        uop_o.pc = pc_i;
        uop_o.inst = inst_i;
        uop_o.kind = OP_NOP;
        uop_o.alu = ALU_ADD;
        uop_o.br = BR_NONE;
        uop_o.mem = MEM_NONE;
        uop_o.sys = SYS_NONE;
        uop_o.rd = inst_i[4:0];
        uop_o.rj = inst_i[9:5];
        uop_o.rk = inst_i[14:10];
        uop_o.predicted_taken = predicted_taken_i;
        uop_o.predicted_target = predicted_target_i;
        uop_o.predicted_history = predicted_history_i;

        if (is_cpucfg) begin
            uop_o.kind = OP_SYSTEM;
            uop_o.sys = SYS_CPUCFG;
            uop_o.rd_we = 1'b1;
            uop_o.use_rj = 1'b1;
            uop_o.serializing = 1'b1;
        end else if (is_csr) begin
            uop_o.kind = OP_SYSTEM;
            uop_o.csr_addr = inst_i[23:10];
            uop_o.rd_we = 1'b1;
            uop_o.serializing = 1'b1;
            uop_o.rk = inst_i[4:0];
            if (inst_i[9:5] == 5'd0) begin
                uop_o.sys = SYS_CSR_RD;
            end else if (inst_i[9:5] == 5'd1) begin
                uop_o.sys = SYS_CSR_WR;
                uop_o.use_rk = 1'b1;
            end else begin
                uop_o.sys = SYS_CSR_XCHG;
                uop_o.use_rj = 1'b1;
                uop_o.use_rk = 1'b1;
            end
        end else if (is_cacop) begin
            uop_o.kind = OP_SYSTEM;
            uop_o.sys = SYS_CACOP;
            uop_o.cacop_code = inst_i[4:0];
            uop_o.use_rj = 1'b1;
            uop_o.imm = sext12(inst_i[21:10]);
            uop_o.serializing = 1'b1;
        end else if (is_tlb_nop) begin
            uop_o.kind = OP_SYSTEM;
            uop_o.sys = SYS_TLB_NOP;
            uop_o.serializing = 1'b1;
        end else unique casez (1'b1)
            (op_31_15 == 17'h00020): begin
                uop_o.kind = OP_ALU;
                uop_o.alu = ALU_ADD;
                uop_o.rd_we = 1'b1;
                uop_o.use_rj = 1'b1;
                uop_o.use_rk = 1'b1;
            end
            (op_31_15 == 17'h00022): begin
                uop_o.kind = OP_ALU;
                uop_o.alu = ALU_SUB;
                uop_o.rd_we = 1'b1;
                uop_o.use_rj = 1'b1;
                uop_o.use_rk = 1'b1;
            end
            (op_31_15 == 17'h00024): begin
                uop_o.kind = OP_ALU;
                uop_o.alu = ALU_SLT;
                uop_o.rd_we = 1'b1;
                uop_o.use_rj = 1'b1;
                uop_o.use_rk = 1'b1;
            end
            (op_31_15 == 17'h00025): begin
                uop_o.kind = OP_ALU;
                uop_o.alu = ALU_SLTU;
                uop_o.rd_we = 1'b1;
                uop_o.use_rj = 1'b1;
                uop_o.use_rk = 1'b1;
            end
            (op_31_15 == 17'h00028): begin
                uop_o.kind = OP_ALU;
                uop_o.alu = ALU_NOR;
                uop_o.rd_we = 1'b1;
                uop_o.use_rj = 1'b1;
                uop_o.use_rk = 1'b1;
            end
            (op_31_15 == 17'h00029): begin
                uop_o.kind = OP_ALU;
                uop_o.alu = ALU_AND;
                uop_o.rd_we = 1'b1;
                uop_o.use_rj = 1'b1;
                uop_o.use_rk = 1'b1;
            end
            (op_31_15 == 17'h0002a): begin
                uop_o.kind = OP_ALU;
                uop_o.alu = ALU_OR;
                uop_o.rd_we = 1'b1;
                uop_o.use_rj = 1'b1;
                uop_o.use_rk = 1'b1;
            end
            (op_31_15 == 17'h0002b): begin
                uop_o.kind = OP_ALU;
                uop_o.alu = ALU_XOR;
                uop_o.rd_we = 1'b1;
                uop_o.use_rj = 1'b1;
                uop_o.use_rk = 1'b1;
            end
            (op_31_15 == 17'h0002e): begin  // sll.w rd, rj, rk
                uop_o.kind = OP_ALU;
                uop_o.alu = ALU_SLL;
                uop_o.rd_we = 1'b1;
                uop_o.use_rj = 1'b1;
                uop_o.use_rk = 1'b1;
            end
            (op_31_15 == 17'h0002f): begin  // srl.w rd, rj, rk
                uop_o.kind = OP_ALU;
                uop_o.alu = ALU_SRL;
                uop_o.rd_we = 1'b1;
                uop_o.use_rj = 1'b1;
                uop_o.use_rk = 1'b1;
            end
            (op_31_15 == 17'h00030): begin  // sra.w rd, rj, rk
                uop_o.kind = OP_ALU;
                uop_o.alu = ALU_SRA;
                uop_o.rd_we = 1'b1;
                uop_o.use_rj = 1'b1;
                uop_o.use_rk = 1'b1;
            end
            (op_31_15 == 17'h00038): begin
                uop_o.kind = OP_MUL;
                uop_o.rd_we = 1'b1;
                uop_o.use_rj = 1'b1;
                uop_o.use_rk = 1'b1;
            end
            (op_31_15 == 17'h00081): begin
                uop_o.kind = OP_ALU;
                uop_o.alu = ALU_SLL;
                uop_o.rd_we = 1'b1;
                uop_o.use_rj = 1'b1;
                uop_o.imm = {27'b0, inst_i[14:10]};
            end
            (op_31_15 == 17'h00089): begin
                uop_o.kind = OP_ALU;
                uop_o.alu = ALU_SRL;
                uop_o.rd_we = 1'b1;
                uop_o.use_rj = 1'b1;
                uop_o.imm = {27'b0, inst_i[14:10]};
            end
            (op_31_15 == 17'h00091): begin
                uop_o.kind = OP_ALU;
                uop_o.alu = ALU_SRA;
                uop_o.rd_we = 1'b1;
                uop_o.use_rj = 1'b1;
                uop_o.imm = {27'b0, inst_i[14:10]};
            end
            (op_31_22 == 10'h00a): begin
                uop_o.kind = OP_ALU;
                uop_o.alu = ALU_ADD;
                uop_o.rd_we = 1'b1;
                uop_o.use_rj = 1'b1;
                uop_o.imm = sext12(inst_i[21:10]);
            end
            (op_31_22 == 10'h00d): begin
                uop_o.kind = OP_ALU;
                uop_o.alu = ALU_AND;
                uop_o.rd_we = 1'b1;
                uop_o.use_rj = 1'b1;
                uop_o.imm = zext12(inst_i[21:10]);
            end
            (op_31_22 == 10'h00e): begin
                uop_o.kind = OP_ALU;
                uop_o.alu = ALU_OR;
                uop_o.rd_we = 1'b1;
                uop_o.use_rj = 1'b1;
                uop_o.imm = zext12(inst_i[21:10]);
            end
            (op_31_22 == 10'h00f): begin
                uop_o.kind = OP_ALU;
                uop_o.alu = ALU_XOR;
                uop_o.rd_we = 1'b1;
                uop_o.use_rj = 1'b1;
                uop_o.imm = zext12(inst_i[21:10]);
            end
            (op_31_22 == 10'h0a0): begin
                uop_o.kind = OP_LOAD;
                uop_o.mem = MEM_LD_B;
                uop_o.rd_we = 1'b1;
                uop_o.use_rj = 1'b1;
                uop_o.imm = sext12(inst_i[21:10]);
            end
            (op_31_22 == 10'h0a2): begin
                uop_o.kind = OP_LOAD;
                uop_o.mem = MEM_LD_W;
                uop_o.rd_we = 1'b1;
                uop_o.use_rj = 1'b1;
                uop_o.imm = sext12(inst_i[21:10]);
            end
            (op_31_22 == 10'h0a4): begin
                uop_o.kind = OP_STORE;
                uop_o.mem = MEM_ST_B;
                uop_o.rk = inst_i[4:0];
                uop_o.use_rj = 1'b1;
                uop_o.use_rk = 1'b1;
                uop_o.imm = sext12(inst_i[21:10]);
            end
            (op_31_22 == 10'h0a6): begin
                uop_o.kind = OP_STORE;
                uop_o.mem = MEM_ST_W;
                uop_o.rk = inst_i[4:0];
                uop_o.use_rj = 1'b1;
                uop_o.use_rk = 1'b1;
                uop_o.imm = sext12(inst_i[21:10]);
            end
            (op_31_25 == 7'h0a): begin
                uop_o.kind = OP_ALU;
                uop_o.alu = ALU_LUI;
                uop_o.rd_we = 1'b1;
                uop_o.imm = {inst_i[24:5], 12'b0};
            end
            (op_31_25 == 7'h0e): begin
                uop_o.kind = OP_ALU;
                uop_o.alu = ALU_ADD;
                uop_o.rd_we = 1'b1;
                uop_o.use_pc = 1'b1;
                uop_o.imm = {inst_i[24:5], 12'b0};
            end
            (op_31_26 == 6'h13): begin
                uop_o.kind = OP_JUMP;
                uop_o.br = BR_JIRL;
                uop_o.rd_we = (inst_i[4:0] != 5'd0);
                uop_o.use_rj = 1'b1;
                uop_o.imm = branch16_imm(inst_i);
            end
            (op_31_26 == 6'h14): begin
                uop_o.kind = OP_JUMP;
                uop_o.br = BR_ALWAYS;
                uop_o.imm = branch26_imm(inst_i);
            end
            (op_31_26 == 6'h15): begin
                uop_o.kind = OP_JUMP;
                uop_o.br = BR_ALWAYS;
                uop_o.rd = 5'd1;
                uop_o.rd_we = 1'b1;
                uop_o.imm = branch26_imm(inst_i);
            end
            (op_31_26 == 6'h16): begin
                uop_o.kind = OP_BRANCH;
                uop_o.br = BR_EQ;
                uop_o.rk = inst_i[4:0];
                uop_o.use_rj = 1'b1;
                uop_o.use_rk = 1'b1;
                uop_o.imm = branch16_imm(inst_i);
            end
            (op_31_26 == 6'h17): begin
                uop_o.kind = OP_BRANCH;
                uop_o.br = BR_NE;
                uop_o.rk = inst_i[4:0];
                uop_o.use_rj = 1'b1;
                uop_o.use_rk = 1'b1;
                uop_o.imm = branch16_imm(inst_i);
            end
            (op_31_26 == 6'h18): begin
                uop_o.kind = OP_BRANCH;
                uop_o.br = BR_LT;
                uop_o.rk = inst_i[4:0];
                uop_o.use_rj = 1'b1;
                uop_o.use_rk = 1'b1;
                uop_o.imm = branch16_imm(inst_i);
            end
            (op_31_26 == 6'h19): begin
                uop_o.kind = OP_BRANCH;
                uop_o.br = BR_GE;
                uop_o.rk = inst_i[4:0];
                uop_o.use_rj = 1'b1;
                uop_o.use_rk = 1'b1;
                uop_o.imm = branch16_imm(inst_i);
            end
            (op_31_26 == 6'h1a): begin
                uop_o.kind = OP_BRANCH;
                uop_o.br = BR_LTU;
                uop_o.rk = inst_i[4:0];
                uop_o.use_rj = 1'b1;
                uop_o.use_rk = 1'b1;
                uop_o.imm = branch16_imm(inst_i);
            end
            (op_31_26 == 6'h1b): begin
                uop_o.kind = OP_BRANCH;
                uop_o.br = BR_GEU;
                uop_o.rk = inst_i[4:0];
                uop_o.use_rj = 1'b1;
                uop_o.use_rk = 1'b1;
                uop_o.imm = branch16_imm(inst_i);
            end
            default: begin
                uop_o.illegal = valid_i;
            end
        endcase
    end
endmodule
