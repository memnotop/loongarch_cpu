`timescale 1ns / 1ps

module newcore_cpu #(
    parameter logic [31:0] RESET_PC = 32'h8000_0000,
    parameter integer ICACHE_INDEX_BITS = 4,
    parameter integer STORE_BUFFER_DEPTH = 4
) (
    input  logic        clk,
    input  logic        rstn,
    output logic        inst_req_valid_o,
    input  logic        inst_req_ready_i,
    output logic [31:0] inst_req_addr_o,
    input  logic        inst_rsp_valid_i,
    input  logic [63:0] inst_rsp_data_i,
    output logic        data_req_valid_o,
    input  logic        data_req_ready_i,
    output logic        data_req_write_o,
    output logic [3:0]  data_req_be_o,
    output logic [31:0] data_req_addr_o,
    output logic [1:0]  data_req_target_o,
    output logic [31:0] data_req_wdata_o,
    input  logic        data_rsp_valid_i,
    input  logic [31:0] data_rsp_rdata_i
);
    import newcore_types::*;

    assign data_req_target_o = classify_data_target(data_req_addr_o);

    typedef enum logic [3:0] {
        C_FETCH_REQ,
        C_FETCH_MISS,
        C_FETCH_WAIT,
        C_EXEC,
        C_EVAL,
        C_DATA_REQ,
        C_DATA_WAIT,
        C_LOAD_CHECK,
        C_LOAD_FWD,
        C_MUL_START,
        C_MUL_WAIT,
        C_WB
    } cpu_state_e;

    localparam integer ICACHE_LINES = 1 << ICACHE_INDEX_BITS;
    localparam integer ICACHE_TAG_BITS = 32 - 3 - ICACHE_INDEX_BITS;

    cpu_state_e state_q;
    logic [31:0] pc_q;
    logic        line_valid_q;
    logic [31:0] line_addr_q;
    logic [63:0] line_data_q;
    logic        ic_valid_q [ICACHE_LINES-1:0];
    logic [ICACHE_TAG_BITS-1:0] ic_tag_q [ICACHE_LINES-1:0];
    logic [63:0] ic_data_q [ICACHE_LINES-1:0];
    logic [ICACHE_INDEX_BITS-1:0] ic_idx;
    logic [ICACHE_TAG_BITS-1:0] ic_tag;
    logic        line_hit;
    logic        ic_hit;
    logic [31:0] fetch_line_addr;
    logic [31:0] regs_q [31:0];
    logic [31:0] current_inst;
    logic [31:0] exec_pc_q;
    logic [31:0] exec_inst_q;
    uop_t dec_uop;
    uop_t ex_uop_q;
    logic [31:0] ex_rj_value_q;
    logic [31:0] ex_rk_value_q;
    logic [31:0] rj_value;
    logic [31:0] rk_value;
    logic [31:0] alu_lhs;
    logic [31:0] alu_rhs;
    logic [31:0] alu_result;
    logic [5:0]  raw_op_31_26;
    logic [6:0]  raw_op_31_25;
    logic [9:0]  raw_op_31_22;
    logic [4:0]  raw_rd;
    logic [4:0]  raw_rj;
    logic [11:0] raw_i12;
    logic [19:0] raw_u20;
    logic        fast_alu_valid;
    logic        fast_jump_valid;
    logic        fast_exec_valid;
    logic [31:0] fast_alu_result;
    logic [31:0] fast_pc_next;
    logic [4:0]  fast_rd;
    logic        fast_rd_we;
    logic [31:0] fast_wb_data;
    logic [31:0] effective_addr;
    logic        branch_taken;
    logic [31:0] branch_target;
    logic [31:0] data_addr_q;
    logic [31:0] data_wdata_q;
    logic [3:0]  data_be_q;
    logic        data_write_q;
    logic [4:0]  load_rd_q;
    mem_op_e     load_op_q;
    logic        wb_rd_we_q;
    logic [4:0]  wb_rd_q;
    logic [31:0] wb_data_q;
    logic        sb_push_valid;
    logic        sb_push_ready;
    logic        sb_drain_valid;
    logic        sb_drain_ready;
    logic [31:0] sb_drain_addr;
    logic [1:0]  sb_drain_target;
    logic [3:0]  sb_drain_be;
    logic [31:0] sb_drain_data;
    logic        sb_fwd_hit;
    logic [3:0]  sb_fwd_be;
    logic [31:0] sb_fwd_data;
    logic        sb_empty;
    logic        sb_full;
    logic        sb_drain_active;
    logic        load_fwd_hit_q;
    logic [3:0]  load_fwd_be_q;
    logic [31:0] load_fwd_data_q;
    logic        load_forward_q;
    logic        load_store_bypass_q;
    logic        direct_data_req_valid;
    logic        mul_valid;
    logic        mul_ready;
    logic [4:0]  mul_rd_q;
    logic [31:0] mul_lhs_q;
    logic [31:0] mul_rhs_q;
    logic        mul_out_valid;
    logic [4:0]  mul_out_rd;
    logic [31:0] mul_out_data;
    integer i;

    assign fetch_line_addr = {pc_q[31:3], 3'b0};
    assign ic_idx = pc_q[ICACHE_INDEX_BITS+2:3];
    assign ic_tag = pc_q[31:ICACHE_INDEX_BITS+3];
    assign line_hit = line_valid_q && (line_addr_q[31:3] == pc_q[31:3]);
    assign ic_hit = ic_valid_q[ic_idx] && (ic_tag_q[ic_idx] == ic_tag);
    assign current_inst = exec_inst_q;
    assign raw_op_31_26 = current_inst[31:26];
    assign raw_op_31_25 = current_inst[31:25];
    assign raw_op_31_22 = current_inst[31:22];
    assign raw_rd = current_inst[4:0];
    assign raw_rj = current_inst[9:5];
    assign raw_i12 = current_inst[21:10];
    assign raw_u20 = current_inst[24:5];
    assign rj_value = (dec_uop.rj == 5'd0) ? 32'b0 : regs_q[dec_uop.rj];
    assign rk_value = (dec_uop.rk == 5'd0) ? 32'b0 : regs_q[dec_uop.rk];
    assign alu_lhs = ex_uop_q.use_pc ? ex_uop_q.pc :
                     ex_uop_q.use_rj ? ex_rj_value_q : 32'b0;
    assign alu_rhs = ex_uop_q.use_rk ? ex_rk_value_q : ex_uop_q.imm;
    assign fast_alu_valid = ((raw_rj == 5'd0) &&
                             ((raw_op_31_22 == 10'h00a) ||
                              (raw_op_31_22 == 10'h00d) ||
                              (raw_op_31_22 == 10'h00e) ||
                              (raw_op_31_22 == 10'h00f))) ||
                            (raw_op_31_25 == 7'h0a) ||
                            (raw_op_31_25 == 7'h0e);
    assign fast_jump_valid = (raw_op_31_26 == 6'h14) || (raw_op_31_26 == 6'h15);
    assign fast_exec_valid = fast_alu_valid || fast_jump_valid;
    assign fast_pc_next = fast_jump_valid ? (exec_pc_q + branch26_imm(current_inst)) : (exec_pc_q + 32'd4);
    assign fast_rd = (raw_op_31_26 == 6'h15) ? 5'd1 : raw_rd;
    assign fast_rd_we = ((fast_alu_valid && (raw_rd != 5'd0)) || (raw_op_31_26 == 6'h15));
    assign fast_wb_data = fast_jump_valid ? (exec_pc_q + 32'd4) : fast_alu_result;
    assign effective_addr = ex_rj_value_q + ex_uop_q.imm;
    assign sb_push_valid = (state_q == C_EVAL) && !ex_uop_q.illegal &&
                           (ex_uop_q.kind == OP_STORE) && !effective_addr[29] &&
                           sb_push_ready;
    assign sb_drain_active = sb_drain_valid && (state_q != C_FETCH_MISS) &&
                             !((state_q == C_DATA_REQ) && !data_write_q && load_store_bypass_q);
    assign sb_drain_ready = sb_drain_active && data_req_ready_i;
    assign load_forward_q = load_fwd_hit_q &&
                            ((load_fwd_be_q & load_be(load_op_q, data_addr_q[1:0])) ==
                             load_be(load_op_q, data_addr_q[1:0]));
    assign direct_data_req_valid = (state_q == C_DATA_REQ) && !sb_drain_active;

    la32_decoder u_decoder (
        .valid_i(state_q == C_EXEC),
        .pc_i(exec_pc_q),
        .inst_i(current_inst),
        .predicted_taken_i(1'b0),
        .predicted_target_i(exec_pc_q + 32'd4),
        .predicted_history_i(6'b0),
        .uop_o(dec_uop)
    );

    alu_unit u_alu (
        .alu_i(ex_uop_q.alu),
        .lhs_i(alu_lhs),
        .rhs_i(alu_rhs),
        .result_o(alu_result)
    );

    mul_pipe #(.LATENCY(4)) u_mul (
        .clk(clk),
        .rstn(rstn),
        .valid_i(mul_valid),
        .rd_i(mul_rd_q),
        .lhs_i(mul_lhs_q),
        .rhs_i(mul_rhs_q),
        .ready_o(mul_ready),
        .early_valid_o(),
        .early_rd_o(),
        .early_result_o(),
        .preview_valid_o(),
        .preview_rd_o(),
        .preview_result_o(),
        .valid_o(mul_out_valid),
        .rd_o(mul_out_rd),
        .result_o(mul_out_data)
    );

    store_buffer #(.DEPTH(STORE_BUFFER_DEPTH)) u_store_buffer (
        .clk(clk),
        .rstn(rstn),
        .push_valid_i(sb_push_valid),
        .push_ready_o(sb_push_ready),
        .push_addr_i(effective_addr),
        .push_target_i(classify_data_target(effective_addr)),
        .push_be_i(store_be(ex_uop_q.mem, effective_addr[1:0])),
        .push_data_i(store_wdata(ex_uop_q.mem, effective_addr[1:0], ex_rk_value_q)),
        .drain_ready_i(sb_drain_ready),
        .drain_valid_o(sb_drain_valid),
        .drain_addr_o(sb_drain_addr),
        .drain_target_o(sb_drain_target),
        .drain_be_o(sb_drain_be),
        .drain_data_o(sb_drain_data),
        .fwd_valid_i(state_q == C_LOAD_CHECK),
        .fwd_addr_i(data_addr_q),
        .fwd_hit_o(sb_fwd_hit),
        .fwd_be_o(sb_fwd_be),
        .fwd_data_o(sb_fwd_data),
        .empty_o(sb_empty),
        .full_o(sb_full)
    );

    function automatic logic [3:0] store_be(input mem_op_e op, input logic [1:0] off);
        unique case (op)
            MEM_ST_B: store_be = 4'b0001 << off;
            MEM_ST_H: store_be = off[1] ? 4'b1100 : 4'b0011;
            default:  store_be = 4'b1111;
        endcase
    endfunction

    function automatic logic [3:0] load_be(input mem_op_e op, input logic [1:0] off);
        unique case (op)
            MEM_LD_B, MEM_LD_BU: load_be = 4'b0001 << off;
            MEM_LD_H, MEM_LD_HU: load_be = off[1] ? 4'b1100 : 4'b0011;
            default:             load_be = 4'b1111;
        endcase
    endfunction

    function automatic logic [31:0] store_wdata(input mem_op_e op, input logic [1:0] off, input logic [31:0] data);
        unique case (op)
            MEM_ST_B: store_wdata = ({4{data[7:0]}} << (off * 8));
            MEM_ST_H: store_wdata = off[1] ? {data[15:0], 16'b0} : {16'b0, data[15:0]};
            default:  store_wdata = data;
        endcase
    endfunction

    function automatic logic [31:0] extend_load(input mem_op_e op, input logic [1:0] off, input logic [31:0] data);
        logic [7:0] b;
        logic [15:0] h;
        begin
            b = data >> (off * 8);
            h = off[1] ? data[31:16] : data[15:0];
            unique case (op)
                MEM_LD_B:  extend_load = {{24{b[7]}}, b};
                MEM_LD_BU: extend_load = {24'b0, b};
                MEM_LD_H:  extend_load = {{16{h[15]}}, h};
                MEM_LD_HU: extend_load = {16'b0, h};
                default:   extend_load = data;
            endcase
        end
    endfunction

    function automatic logic branch_eval(input br_op_e op, input logic [31:0] lhs, input logic [31:0] rhs);
        unique case (op)
            BR_EQ:     branch_eval = (lhs == rhs);
            BR_NE:     branch_eval = (lhs != rhs);
            BR_LT:     branch_eval = ($signed(lhs) < $signed(rhs));
            BR_GE:     branch_eval = ($signed(lhs) >= $signed(rhs));
            BR_LTU:    branch_eval = (lhs < rhs);
            BR_GEU:    branch_eval = (lhs >= rhs);
            BR_ALWAYS: branch_eval = 1'b1;
            BR_JIRL:   branch_eval = 1'b1;
            default:   branch_eval = 1'b0;
        endcase
    endfunction

    function automatic logic [31:0] branch26_imm(input logic [31:0] inst);
        branch26_imm = {{4{inst[9]}}, inst[9:0], inst[25:10], 2'b00};
    endfunction

    always_comb begin
        unique case (1'b1)
            (raw_op_31_22 == 10'h00a): fast_alu_result = {{20{raw_i12[11]}}, raw_i12};
            (raw_op_31_22 == 10'h00d): fast_alu_result = 32'b0;
            (raw_op_31_22 == 10'h00e): fast_alu_result = {20'b0, raw_i12};
            (raw_op_31_22 == 10'h00f): fast_alu_result = {20'b0, raw_i12};
            (raw_op_31_25 == 7'h0a):  fast_alu_result = {raw_u20, 12'b0};
            (raw_op_31_25 == 7'h0e):  fast_alu_result = exec_pc_q + {raw_u20, 12'b0};
            default:                   fast_alu_result = 32'b0;
        endcase
    end

    always_comb begin
        branch_taken = branch_eval(ex_uop_q.br, ex_rj_value_q, ex_rk_value_q);
        branch_target = (ex_uop_q.br == BR_JIRL) ? (ex_rj_value_q + ex_uop_q.imm) : (ex_uop_q.pc + ex_uop_q.imm);

        inst_req_valid_o = 1'b0;
        inst_req_addr_o = fetch_line_addr;
        data_req_valid_o = 1'b0;
        data_req_write_o = data_write_q;
        data_req_be_o = data_be_q;
        data_req_addr_o = data_addr_q;
        data_req_wdata_o = data_wdata_q;
        mul_valid = 1'b0;

        unique case (state_q)
            C_FETCH_MISS: begin
                inst_req_valid_o = 1'b1;
            end
            C_DATA_REQ: begin
                if (direct_data_req_valid) begin
                    data_req_valid_o = 1'b1;
                end
            end
            C_MUL_START: begin
                mul_valid = 1'b1;
            end
            default: begin
            end
        endcase

        if (sb_drain_active) begin
            data_req_valid_o = 1'b1;
            data_req_write_o = 1'b1;
            data_req_be_o = sb_drain_be;
            data_req_addr_o = sb_drain_addr;
            data_req_wdata_o = sb_drain_data;
        end
    end

    function automatic logic [31:0] pick_inst(input logic [63:0] line, input logic pc_bit2);
        pick_inst = pc_bit2 ? line[63:32] : line[31:0];
    endfunction

    always_ff @(posedge clk) begin
        if (!rstn) begin
            state_q <= C_FETCH_REQ;
            pc_q <= RESET_PC;
            exec_pc_q <= 32'b0;
            exec_inst_q <= 32'b0;
            ex_uop_q <= '0;
            ex_rj_value_q <= 32'b0;
            ex_rk_value_q <= 32'b0;
            line_valid_q <= 1'b0;
            line_addr_q <= 32'b0;
            line_data_q <= 64'b0;
            data_addr_q <= 32'b0;
            data_wdata_q <= 32'b0;
            data_be_q <= 4'b0;
            data_write_q <= 1'b0;
            load_rd_q <= 5'b0;
            load_op_q <= MEM_NONE;
            wb_rd_we_q <= 1'b0;
            wb_rd_q <= 5'b0;
            wb_data_q <= 32'b0;
            load_fwd_hit_q <= 1'b0;
            load_fwd_be_q <= 4'b0;
            load_fwd_data_q <= 32'b0;
            load_store_bypass_q <= 1'b0;
            mul_rd_q <= 5'b0;
            mul_lhs_q <= 32'b0;
            mul_rhs_q <= 32'b0;
            for (i = 0; i < 32; i = i + 1) begin
                regs_q[i] <= 32'b0;
            end
            for (i = 0; i < ICACHE_LINES; i = i + 1) begin
                ic_valid_q[i] <= 1'b0;
            end
        end else begin
            regs_q[0] <= 32'b0;
            unique case (state_q)
                C_FETCH_REQ: begin
                    if (line_hit) begin
                        exec_pc_q <= pc_q;
                        exec_inst_q <= pick_inst(line_data_q, pc_q[2]);
                        state_q <= C_EXEC;
                    end else if (ic_hit) begin
                        line_valid_q <= 1'b1;
                        line_addr_q <= fetch_line_addr;
                        line_data_q <= ic_data_q[ic_idx];
                        exec_pc_q <= pc_q;
                        exec_inst_q <= pick_inst(ic_data_q[ic_idx], pc_q[2]);
                        state_q <= C_EXEC;
                    end else begin
                        state_q <= C_FETCH_MISS;
                    end
                end
                C_FETCH_MISS: begin
                    if (inst_req_ready_i) begin
                        state_q <= C_FETCH_WAIT;
                    end
                end
                C_FETCH_WAIT: begin
                    if (inst_rsp_valid_i) begin
                        line_valid_q <= 1'b1;
                        line_addr_q <= fetch_line_addr;
                        line_data_q <= inst_rsp_data_i;
                        ic_valid_q[ic_idx] <= 1'b1;
                        ic_tag_q[ic_idx] <= ic_tag;
                        ic_data_q[ic_idx] <= inst_rsp_data_i;
                        exec_pc_q <= pc_q;
                        exec_inst_q <= pick_inst(inst_rsp_data_i, pc_q[2]);
                        state_q <= C_EXEC;
                    end
                end
                C_EXEC: begin
                    if (fast_exec_valid) begin
                        wb_rd_we_q <= fast_rd_we;
                        wb_rd_q <= fast_rd;
                        wb_data_q <= fast_wb_data;
                        pc_q <= fast_pc_next;
                        state_q <= fast_rd_we ? C_WB : C_FETCH_REQ;
                    end else if (dec_uop.illegal) begin
                        wb_rd_we_q <= 1'b0;
                        pc_q <= dec_uop.pc + 32'd4;
                        state_q <= C_FETCH_REQ;
                    end else begin
                            unique case (dec_uop.kind)
                                OP_JUMP: begin
                                    ex_uop_q <= dec_uop;
                                    ex_rj_value_q <= rj_value;
                                    ex_rk_value_q <= rk_value;
                                    state_q <= C_EVAL;
                                end
                                default: begin
                                    ex_uop_q <= dec_uop;
                                    ex_rj_value_q <= rj_value;
                                    ex_rk_value_q <= rk_value;
                                    state_q <= C_EVAL;
                                end
                            endcase
                    end
                end
                C_EVAL: begin
                    if (ex_uop_q.illegal) begin
                        wb_rd_we_q <= 1'b0;
                        pc_q <= ex_uop_q.pc + 32'd4;
                        state_q <= C_FETCH_REQ;
                    end else begin
                        unique case (ex_uop_q.kind)
                            OP_ALU: begin
                                wb_rd_we_q <= ex_uop_q.rd_we && (ex_uop_q.rd != 5'd0);
                                wb_rd_q <= ex_uop_q.rd;
                                wb_data_q <= alu_result;
                                pc_q <= ex_uop_q.pc + 32'd4;
                                state_q <= (ex_uop_q.rd_we && (ex_uop_q.rd != 5'd0)) ? C_WB : C_FETCH_REQ;
                            end
                            OP_MUL: begin
                                mul_rd_q <= ex_uop_q.rd;
                                mul_lhs_q <= ex_rj_value_q;
                                mul_rhs_q <= ex_rk_value_q;
                                state_q <= C_MUL_START;
                            end
                            OP_LOAD: begin
                                data_addr_q <= effective_addr;
                                data_wdata_q <= 32'b0;
                                data_be_q <= 4'b1111;
                                data_write_q <= 1'b0;
                                load_rd_q <= ex_uop_q.rd;
                                load_op_q <= ex_uop_q.mem;
                                load_store_bypass_q <= sb_empty;
                                state_q <= sb_empty ? C_DATA_REQ : C_LOAD_CHECK;
                            end
                            OP_STORE: begin
                                ic_valid_q[effective_addr[ICACHE_INDEX_BITS+2:3]] <= 1'b0;
                                if (!effective_addr[29] && sb_push_ready) begin
                                    pc_q <= ex_uop_q.pc + 32'd4;
                                    state_q <= C_FETCH_REQ;
                                end else begin
                                    data_addr_q <= effective_addr;
                                    data_wdata_q <= store_wdata(ex_uop_q.mem, effective_addr[1:0], ex_rk_value_q);
                                    data_be_q <= store_be(ex_uop_q.mem, effective_addr[1:0]);
                                    data_write_q <= 1'b1;
                                    load_rd_q <= 5'b0;
                                    load_op_q <= MEM_NONE;
                                    state_q <= C_DATA_REQ;
                                end
                            end
                            OP_BRANCH, OP_JUMP: begin
                                wb_rd_we_q <= ex_uop_q.rd_we && (ex_uop_q.rd != 5'd0);
                                wb_rd_q <= ex_uop_q.rd;
                                wb_data_q <= ex_uop_q.pc + 32'd4;
                                pc_q <= branch_taken ? branch_target : (ex_uop_q.pc + 32'd4);
                                state_q <= (ex_uop_q.rd_we && (ex_uop_q.rd != 5'd0)) ? C_WB : C_FETCH_REQ;
                            end
                            default: begin
                                wb_rd_we_q <= 1'b0;
                                pc_q <= ex_uop_q.pc + 32'd4;
                                state_q <= C_FETCH_REQ;
                            end
                        endcase
                    end
                end
                C_LOAD_CHECK: begin
                    load_fwd_hit_q <= sb_fwd_hit;
                    load_fwd_be_q <= sb_fwd_be;
                    load_fwd_data_q <= sb_fwd_data;
                    load_store_bypass_q <= !sb_fwd_hit;
                    state_q <= C_LOAD_FWD;
                end
                C_LOAD_FWD: begin
                    if (load_forward_q) begin
                        wb_rd_we_q <= (load_rd_q != 5'd0);
                        wb_rd_q <= load_rd_q;
                        wb_data_q <= extend_load(load_op_q, data_addr_q[1:0], load_fwd_data_q);
                        pc_q <= ex_uop_q.pc + 32'd4;
                        state_q <= (load_rd_q != 5'd0) ? C_WB : C_FETCH_REQ;
                    end else begin
                        state_q <= C_DATA_REQ;
                    end
                end
                C_DATA_REQ: begin
                    if (direct_data_req_valid && data_req_ready_i) begin
                        if (data_write_q) begin
                            pc_q <= ex_uop_q.pc + 32'd4;
                            state_q <= C_FETCH_REQ;
                        end else begin
                            state_q <= C_DATA_WAIT;
                        end
                    end
                end
                C_DATA_WAIT: begin
                    if (data_rsp_valid_i) begin
                        wb_rd_we_q <= !data_write_q && (load_rd_q != 5'd0);
                        wb_rd_q <= load_rd_q;
                        wb_data_q <= extend_load(load_op_q, data_addr_q[1:0], data_rsp_rdata_i);
                        pc_q <= ex_uop_q.pc + 32'd4;
                        state_q <= (!data_write_q && (load_rd_q != 5'd0)) ? C_WB : C_FETCH_REQ;
                    end
                end
                C_MUL_START: begin
                    if (mul_ready) begin
                        state_q <= C_MUL_WAIT;
                    end
                end
                C_MUL_WAIT: begin
                    if (mul_out_valid) begin
                        wb_rd_we_q <= (mul_out_rd != 5'd0);
                        wb_rd_q <= mul_out_rd;
                        wb_data_q <= mul_out_data;
                        pc_q <= ex_uop_q.pc + 32'd4;
                        state_q <= (mul_out_rd != 5'd0) ? C_WB : C_FETCH_REQ;
                    end
                end
                C_WB: begin
                    if (wb_rd_we_q && (wb_rd_q != 5'd0)) begin
                        regs_q[wb_rd_q] <= wb_data_q;
                    end
                    wb_rd_we_q <= 1'b0;
                    if (line_hit) begin
                        exec_pc_q <= pc_q;
                        exec_inst_q <= pick_inst(line_data_q, pc_q[2]);
                        state_q <= C_EXEC;
                    end else if (ic_hit) begin
                        line_valid_q <= 1'b1;
                        line_addr_q <= fetch_line_addr;
                        line_data_q <= ic_data_q[ic_idx];
                        exec_pc_q <= pc_q;
                        exec_inst_q <= pick_inst(ic_data_q[ic_idx], pc_q[2]);
                        state_q <= C_EXEC;
                    end else begin
                        state_q <= C_FETCH_MISS;
                    end
                end
                default: begin
                    state_q <= C_FETCH_REQ;
                end
            endcase
        end
    end
endmodule
