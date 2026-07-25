`timescale 1ns / 1ps

module micro_window_cpu #(
    parameter integer WINDOW_DEPTH = 4,
    parameter integer ICACHE_INDEX_BITS = 4,
    parameter integer STORE_BUFFER_DEPTH = 4,
    parameter logic [31:0] RESET_PC = 32'h8000_0000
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
    input  logic [31:0] data_rsp_rdata_i,

    output logic        trace_valid_o,
    output logic [4:0]  trace_rd_o,
    output logic [31:0] trace_data_o
);
    import newcore_types::*;

    assign data_req_target_o = classify_data_target(data_req_addr_o);

    localparam integer TAG_WIDTH = (WINDOW_DEPTH <= 2) ? 1 : $clog2(WINDOW_DEPTH);
    typedef logic [TAG_WIDTH-1:0] tag_t;
    localparam tag_t LAST_TAG = TAG_WIDTH'(WINDOW_DEPTH - 1);

    typedef struct packed {
        logic        valid;
        logic        issued;
        logic        done;
        uop_t        uop;
        logic        src1_ready;
        tag_t        src1_tag;
        logic [31:0] src1_data;
        logic        src2_ready;
        tag_t        src2_tag;
        logic [31:0] src2_data;
        logic [31:0] result;
        logic [31:0] store_addr;
        logic [3:0]  store_be;
        logic [31:0] store_data;
    } window_entry_t;

    typedef struct packed {
        logic        ready;
        tag_t        tag;
        logic [31:0] data;
    } source_value_t;

    window_entry_t entries_q [WINDOW_DEPTH-1:0];
    tag_t head_q;
    tag_t tail_q;
    logic [TAG_WIDTH:0] count_q;
    logic [31:0] regs_q [31:0];
    logic        map_valid_q [31:0];
    tag_t        map_tag_q [31:0];
    logic        control_pending_q;

    logic        fetch_valid;
    logic [31:0] fetch_pc;
    logic [31:0] fetch_inst;
    logic        fetch_ready;
    logic        frontend_flush;
    logic [31:0] frontend_flush_pc;
    logic        control_result_valid_q;
    logic        control_result_taken_q;
    logic [31:0] control_result_pc_q;
    logic        icache_invalidate;
    logic [31:0] icache_invalidate_addr;
    uop_t        decoded_uop;
    logic        decode_stage_valid_q;
    uop_t        decode_stage_uop_q;
    logic        decode_stage_ready;
    logic        decode_stage_fill;
    logic        allocating_control;

    logic        alloc_fire;
    logic        window_alloc_ready;
    source_value_t alloc_src1;
    source_value_t alloc_src2;

    logic        issue_valid;
    tag_t        issue_tag;
    logic        issue_fire;
    logic        issue_lane_ready;
    tag_t        age_tag0;
    tag_t        age_tag1;
    tag_t        age_tag2;
    tag_t        age_tag3;
    logic        age_mem0;
    logic        age_mem1;
    logic        age_mem2;
    logic        age_candidate0;
    logic        age_candidate1;
    logic        age_candidate2;
    logic        age_candidate3;

    logic        exec_valid_q;
    tag_t        exec_tag_q;
    uop_t        exec_uop_q;
    logic [31:0] exec_src1_q;
    logic [31:0] exec_src2_q;
    logic [31:0] exec_alu_lhs_q;
    logic [31:0] exec_alu_rhs_q;
    logic [31:0] exec_lhs;
    logic [31:0] exec_rhs;
    logic [31:0] exec_alu_result;
    logic        exec_can_finish;
    logic        exec_finish;
    logic        exec_done_valid;
    logic [31:0] exec_result;
    logic        exec_write_done;
    logic        exec_branch_taken;
    logic [31:0] exec_branch_target;
    logic [31:0] exec_store_addr;
    logic [3:0]  exec_store_be;
    logic [31:0] exec_store_data;

    logic        mul_ready;
    logic        mul_out_valid;
    logic [4:0]  mul_out_tag_wide;
    tag_t        mul_out_tag;
    logic [31:0] mul_out_data;
    logic        mul_write_done;

    logic        mem_load_ready;
    logic        mem_load_done;
    tag_t        mem_load_done_tag;
    logic [31:0] mem_load_done_data;
    logic        mem_load_write_done;
    logic        mem_store_valid;
    logic        mem_store_ready;
    logic        mem_store_empty;

    logic        retire_candidate;
    logic        retire_fire;
    window_entry_t head_entry;
    integer i;

    function automatic tag_t increment_tag(input tag_t base);
        if (base == LAST_TAG) begin
            increment_tag = '0;
        end else begin
            increment_tag = base + 1'b1;
        end
    endfunction

    function automatic logic is_memory(input uop_t uop);
        is_memory = (uop.kind == OP_LOAD) || (uop.kind == OP_STORE);
    endfunction

    function automatic logic [3:0] store_be(input mem_op_e op, input logic [1:0] offset);
        unique case (op)
            MEM_ST_B: store_be = 4'b0001 << offset;
            MEM_ST_H: store_be = offset[1] ? 4'b1100 : 4'b0011;
            default:  store_be = 4'b1111;
        endcase
    endfunction

    function automatic logic [31:0] store_data(
        input mem_op_e op,
        input logic [1:0] offset,
        input logic [31:0] data
    );
        unique case (op)
            MEM_ST_B: store_data = ({4{data[7:0]}} << (offset * 8));
            MEM_ST_H: store_data = offset[1] ? {data[15:0], 16'b0} : {16'b0, data[15:0]};
            default:  store_data = data;
        endcase
    endfunction

    function automatic logic branch_taken(
        input br_op_e op,
        input logic [31:0] lhs,
        input logic [31:0] rhs
    );
        unique case (op)
            BR_EQ:     branch_taken = (lhs == rhs);
            BR_NE:     branch_taken = (lhs != rhs);
            BR_LT:     branch_taken = ($signed(lhs) < $signed(rhs));
            BR_GE:     branch_taken = ($signed(lhs) >= $signed(rhs));
            BR_LTU:    branch_taken = (lhs < rhs);
            BR_GEU:    branch_taken = (lhs >= rhs);
            BR_ALWAYS: branch_taken = 1'b1;
            BR_JIRL:   branch_taken = 1'b1;
            default:   branch_taken = 1'b0;
        endcase
    endfunction

    function automatic source_value_t resolve_source(
        input logic use_source,
        input logic [4:0] reg_index
    );
        source_value_t value;
        tag_t producer;
        begin
            value.ready = 1'b1;
            value.tag = '0;
            value.data = 32'b0;
            producer = '0;
            if (use_source && (reg_index != 5'd0)) begin
                if (map_valid_q[reg_index]) begin
                    producer = map_tag_q[reg_index];
                    value.ready = 1'b0;
                    value.tag = producer;
                    if (exec_write_done && (exec_tag_q == producer)) begin
                        value.ready = 1'b1;
                        value.data = exec_result;
                    end else if (mem_load_write_done && (mem_load_done_tag == producer)) begin
                        value.ready = 1'b1;
                        value.data = mem_load_done_data;
                    end else if (mul_write_done && (mul_out_tag == producer)) begin
                        value.ready = 1'b1;
                        value.data = mul_out_data;
                    end else if (entries_q[producer].done) begin
                        value.ready = 1'b1;
                        value.data = entries_q[producer].result;
                    end
                end else begin
                    value.data = regs_q[reg_index];
                end
            end
            resolve_source = value;
        end
    endfunction

    instruction_frontend #(
        .FIFO_DEPTH(8),
        .CACHE_INDEX_BITS(ICACHE_INDEX_BITS),
        .RESET_PC(RESET_PC)
    ) u_frontend (
        .clk(clk),
        .rstn(rstn),
        .flush_valid_i(frontend_flush),
        .flush_pc_i(frontend_flush_pc),
        .invalidate_valid_i(icache_invalidate),
        .invalidate_addr_i(icache_invalidate_addr),
        .imem_req_valid_o(inst_req_valid_o),
        .imem_req_ready_i(inst_req_ready_i),
        .imem_req_addr_o(inst_req_addr_o),
        .imem_rsp_valid_i(inst_rsp_valid_i),
        .imem_rsp_data_i(inst_rsp_data_i),
        .fetch_valid_o(fetch_valid),
        .fetch_pc_o(fetch_pc),
        .fetch_inst_o(fetch_inst),
        .fetch_ready_i(fetch_ready)
    );

    la32_decoder u_decoder (
        .valid_i(fetch_valid),
        .pc_i(fetch_pc),
        .inst_i(fetch_inst),
        .predicted_taken_i(1'b0),
        .predicted_target_i(fetch_pc + 32'd4),
        .predicted_history_i(6'b0),
        .uop_o(decoded_uop)
    );

    alu_unit u_alu (
        .alu_i(exec_uop_q.alu),
        .lhs_i(exec_lhs),
        .rhs_i(exec_rhs),
        .result_o(exec_alu_result)
    );

    mul_pipe #(.LATENCY(4)) u_multiplier (
        .clk(clk),
        .rstn(rstn),
        .valid_i(exec_finish && (exec_uop_q.kind == OP_MUL)),
        .rd_i({{(5-TAG_WIDTH){1'b0}}, exec_tag_q}),
        .lhs_i(exec_src1_q),
        .rhs_i(exec_src2_q),
        .ready_o(mul_ready),
        .early_valid_o(),
        .early_rd_o(),
        .early_result_o(),
        .preview_valid_o(),
        .preview_rd_o(),
        .preview_result_o(),
        .valid_o(mul_out_valid),
        .rd_o(mul_out_tag_wide),
        .result_o(mul_out_data)
    );

    memory_lane #(
        .TAG_WIDTH(TAG_WIDTH),
        .STORE_BUFFER_DEPTH(STORE_BUFFER_DEPTH)
    ) u_memory_lane (
        .clk(clk),
        .rstn(rstn),
        .load_valid_i(exec_finish && (exec_uop_q.kind == OP_LOAD)),
        .load_ready_o(mem_load_ready),
        .load_tag_i(exec_tag_q),
        .load_op_i(exec_uop_q.mem),
        .load_addr_i(exec_src1_q + exec_uop_q.imm),
        .load_done_o(mem_load_done),
        .load_done_tag_o(mem_load_done_tag),
        .load_done_data_o(mem_load_done_data),
        .store_valid_i(mem_store_valid),
        .store_ready_o(mem_store_ready),
        .store_addr_i(head_entry.store_addr),
        .store_be_i(head_entry.store_be),
        .store_data_i(head_entry.store_data),
        .store_empty_o(mem_store_empty),
        .icache_invalidate_o(icache_invalidate),
        .icache_invalidate_addr_o(icache_invalidate_addr),
        .data_req_valid_o(data_req_valid_o),
        .data_req_ready_i(data_req_ready_i),
        .data_req_write_o(data_req_write_o),
        .data_req_be_o(data_req_be_o),
        .data_req_addr_o(data_req_addr_o),
        .data_req_wdata_o(data_req_wdata_o),
        .data_rsp_valid_i(data_rsp_valid_i),
        .data_rsp_rdata_i(data_rsp_rdata_i)
    );

    assign head_entry = entries_q[head_q];
    assign retire_candidate = (count_q != 0) && head_entry.valid && head_entry.done;
    assign mem_store_valid = retire_candidate && (head_entry.uop.kind == OP_STORE);
    assign retire_fire = retire_candidate &&
                         ((head_entry.uop.kind != OP_STORE) || mem_store_ready);

    assign window_alloc_ready = (count_q < WINDOW_DEPTH[TAG_WIDTH:0]) && !control_pending_q;
    assign alloc_fire = decode_stage_valid_q && window_alloc_ready;
    assign allocating_control = alloc_fire && !decode_stage_uop_q.illegal &&
                                ((decode_stage_uop_q.kind == OP_BRANCH) ||
                                 (decode_stage_uop_q.kind == OP_JUMP));
    assign decode_stage_ready = !decode_stage_valid_q || alloc_fire;
    assign fetch_ready = decode_stage_ready && !allocating_control && !control_pending_q;
    assign decode_stage_fill = fetch_valid && fetch_ready;
    always_comb begin
        alloc_src1 = resolve_source(decode_stage_uop_q.use_rj, decode_stage_uop_q.rj);
        alloc_src2 = resolve_source(decode_stage_uop_q.use_rk, decode_stage_uop_q.rk);
    end

    assign exec_lhs = exec_alu_lhs_q;
    assign exec_rhs = exec_alu_rhs_q;
    assign exec_branch_taken = branch_taken(exec_uop_q.br, exec_src1_q, exec_src2_q);
    assign exec_branch_target = (exec_uop_q.br == BR_JIRL)
        ? (exec_src1_q + exec_uop_q.imm)
        : (exec_uop_q.pc + exec_uop_q.imm);
    assign exec_store_addr = exec_src1_q + exec_uop_q.imm;
    assign exec_store_be = store_be(exec_uop_q.mem, exec_store_addr[1:0]);
    assign exec_store_data = store_data(exec_uop_q.mem, exec_store_addr[1:0], exec_src2_q);

    always_comb begin
        unique case (exec_uop_q.kind)
            OP_LOAD: exec_can_finish = mem_load_ready;
            OP_MUL:  exec_can_finish = mul_ready;
            default: exec_can_finish = 1'b1;
        endcase
    end
    assign exec_finish = exec_valid_q && exec_can_finish;
    assign exec_done_valid = exec_finish &&
                             (exec_uop_q.kind != OP_LOAD) &&
                             (exec_uop_q.kind != OP_MUL);
    assign exec_result = ((exec_uop_q.kind == OP_BRANCH) || (exec_uop_q.kind == OP_JUMP))
        ? (exec_uop_q.pc + 32'd4)
        : exec_alu_result;
    assign exec_write_done = exec_done_valid && exec_uop_q.rd_we &&
                             (exec_uop_q.rd != 5'd0);
    assign mul_out_tag = mul_out_tag_wide[TAG_WIDTH-1:0];
    assign mul_write_done = mul_out_valid && entries_q[mul_out_tag].uop.rd_we &&
                            (entries_q[mul_out_tag].uop.rd != 5'd0);
    assign mem_load_write_done = mem_load_done && entries_q[mem_load_done_tag].uop.rd_we &&
                                 (entries_q[mem_load_done_tag].uop.rd != 5'd0);

    assign frontend_flush = control_result_valid_q && control_result_taken_q;
    assign frontend_flush_pc = control_result_pc_q;
    assign issue_lane_ready = !exec_valid_q || exec_finish;

    assign age_tag0 = head_q;
    assign age_tag1 = increment_tag(age_tag0);
    assign age_tag2 = increment_tag(age_tag1);
    assign age_tag3 = increment_tag(age_tag2);
    assign age_mem0 = (count_q > 0) && entries_q[age_tag0].valid &&
                      is_memory(entries_q[age_tag0].uop);
    assign age_mem1 = (count_q > 1) && entries_q[age_tag1].valid &&
                      is_memory(entries_q[age_tag1].uop);
    assign age_mem2 = (count_q > 2) && entries_q[age_tag2].valid &&
                      is_memory(entries_q[age_tag2].uop);
    assign age_candidate0 = (count_q > 0) && entries_q[age_tag0].valid &&
                            !entries_q[age_tag0].issued && entries_q[age_tag0].src1_ready &&
                            entries_q[age_tag0].src2_ready;
    assign age_candidate1 = (count_q > 1) && entries_q[age_tag1].valid &&
                            !entries_q[age_tag1].issued && entries_q[age_tag1].src1_ready &&
                            entries_q[age_tag1].src2_ready &&
                            (!is_memory(entries_q[age_tag1].uop) || !age_mem0);
    assign age_candidate2 = (count_q > 2) && entries_q[age_tag2].valid &&
                            !entries_q[age_tag2].issued && entries_q[age_tag2].src1_ready &&
                            entries_q[age_tag2].src2_ready &&
                            (!is_memory(entries_q[age_tag2].uop) || !(age_mem0 || age_mem1));
    assign age_candidate3 = (count_q > 3) && entries_q[age_tag3].valid &&
                            !entries_q[age_tag3].issued && entries_q[age_tag3].src1_ready &&
                            entries_q[age_tag3].src2_ready &&
                            (!is_memory(entries_q[age_tag3].uop) ||
                             !(age_mem0 || age_mem1 || age_mem2));

    always_comb begin
        issue_valid = issue_lane_ready;
        if (age_candidate0) begin
            issue_tag = age_tag0;
        end else if (age_candidate1) begin
            issue_tag = age_tag1;
        end else if (age_candidate2) begin
            issue_tag = age_tag2;
        end else if (age_candidate3) begin
            issue_tag = age_tag3;
        end else begin
            issue_valid = 1'b0;
            issue_tag = '0;
        end
    end
    assign issue_fire = issue_valid && issue_lane_ready;

    always_ff @(posedge clk) begin
        if (!rstn) begin
            head_q <= '0;
            tail_q <= '0;
            count_q <= '0;
            control_pending_q <= 1'b0;
            control_result_valid_q <= 1'b0;
            control_result_taken_q <= 1'b0;
            control_result_pc_q <= 32'b0;
            decode_stage_valid_q <= 1'b0;
            decode_stage_uop_q <= '0;
            exec_valid_q <= 1'b0;
            exec_tag_q <= '0;
            exec_uop_q <= '0;
            exec_src1_q <= 32'b0;
            exec_src2_q <= 32'b0;
            exec_alu_lhs_q <= 32'b0;
            exec_alu_rhs_q <= 32'b0;
            trace_valid_o <= 1'b0;
            trace_rd_o <= 5'b0;
            trace_data_o <= 32'b0;
            for (i = 0; i < WINDOW_DEPTH; i = i + 1) begin
                entries_q[i] <= '0;
            end
            for (i = 0; i < 32; i = i + 1) begin
                regs_q[i] <= 32'b0;
                map_valid_q[i] <= 1'b0;
                map_tag_q[i] <= '0;
            end
        end else begin
            regs_q[0] <= 32'b0;
            trace_valid_o <= 1'b0;

            if (control_result_valid_q) begin
                control_result_valid_q <= 1'b0;
                control_pending_q <= 1'b0;
            end

            if (alloc_fire) begin
                decode_stage_valid_q <= 1'b0;
            end
            if (decode_stage_fill) begin
                decode_stage_valid_q <= 1'b1;
                decode_stage_uop_q <= decoded_uop;
            end

            if (exec_done_valid) begin
                entries_q[exec_tag_q].done <= 1'b1;
                entries_q[exec_tag_q].result <= exec_result;
                if (exec_uop_q.kind == OP_STORE) begin
                    entries_q[exec_tag_q].store_addr <= exec_store_addr;
                    entries_q[exec_tag_q].store_be <= exec_store_be;
                    entries_q[exec_tag_q].store_data <= exec_store_data;
                end
            end
            if (mem_load_done) begin
                entries_q[mem_load_done_tag].done <= 1'b1;
                entries_q[mem_load_done_tag].result <= mem_load_done_data;
            end
            if (mul_out_valid) begin
                entries_q[mul_out_tag].done <= 1'b1;
                entries_q[mul_out_tag].result <= mul_out_data;
            end

            for (i = 0; i < WINDOW_DEPTH; i = i + 1) begin
                if (entries_q[i].valid) begin
                    if (!entries_q[i].src1_ready) begin
                        if (exec_write_done && (entries_q[i].src1_tag == exec_tag_q)) begin
                            entries_q[i].src1_ready <= 1'b1;
                            entries_q[i].src1_data <= exec_result;
                        end else if (mem_load_write_done &&
                                     (entries_q[i].src1_tag == mem_load_done_tag)) begin
                            entries_q[i].src1_ready <= 1'b1;
                            entries_q[i].src1_data <= mem_load_done_data;
                        end else if (mul_write_done && (entries_q[i].src1_tag == mul_out_tag)) begin
                            entries_q[i].src1_ready <= 1'b1;
                            entries_q[i].src1_data <= mul_out_data;
                        end
                    end
                    if (!entries_q[i].src2_ready) begin
                        if (exec_write_done && (entries_q[i].src2_tag == exec_tag_q)) begin
                            entries_q[i].src2_ready <= 1'b1;
                            entries_q[i].src2_data <= exec_result;
                        end else if (mem_load_write_done &&
                                     (entries_q[i].src2_tag == mem_load_done_tag)) begin
                            entries_q[i].src2_ready <= 1'b1;
                            entries_q[i].src2_data <= mem_load_done_data;
                        end else if (mul_write_done && (entries_q[i].src2_tag == mul_out_tag)) begin
                            entries_q[i].src2_ready <= 1'b1;
                            entries_q[i].src2_data <= mul_out_data;
                        end
                    end
                end
            end

            if (exec_finish) begin
                exec_valid_q <= 1'b0;
                if ((exec_uop_q.kind == OP_BRANCH) || (exec_uop_q.kind == OP_JUMP)) begin
                    control_result_valid_q <= 1'b1;
                    control_result_taken_q <= exec_branch_taken;
                    control_result_pc_q <= exec_branch_target;
                end
            end
            if (issue_fire) begin
                exec_valid_q <= 1'b1;
                exec_tag_q <= issue_tag;
                exec_uop_q <= entries_q[issue_tag].uop;
                exec_src1_q <= entries_q[issue_tag].src1_data;
                exec_src2_q <= entries_q[issue_tag].src2_data;
                exec_alu_lhs_q <= entries_q[issue_tag].uop.use_pc
                    ? entries_q[issue_tag].uop.pc
                    : entries_q[issue_tag].uop.use_rj
                        ? entries_q[issue_tag].src1_data
                        : 32'b0;
                exec_alu_rhs_q <= entries_q[issue_tag].uop.use_rk
                    ? entries_q[issue_tag].src2_data
                    : entries_q[issue_tag].uop.imm;
                entries_q[issue_tag].issued <= 1'b1;
            end

            if (retire_fire) begin
                entries_q[head_q].valid <= 1'b0;
                head_q <= increment_tag(head_q);
                if (head_entry.uop.rd_we && (head_entry.uop.rd != 5'd0)) begin
                    regs_q[head_entry.uop.rd] <= head_entry.result;
                    trace_valid_o <= 1'b1;
                    trace_rd_o <= head_entry.uop.rd;
                    trace_data_o <= head_entry.result;
                    if (map_valid_q[head_entry.uop.rd] &&
                        (map_tag_q[head_entry.uop.rd] == head_q)) begin
                        map_valid_q[head_entry.uop.rd] <= 1'b0;
                    end
                end
            end

            if (alloc_fire) begin
                entries_q[tail_q].valid <= 1'b1;
                entries_q[tail_q].issued <= decode_stage_uop_q.illegal;
                entries_q[tail_q].done <= decode_stage_uop_q.illegal;
                entries_q[tail_q].uop <= decode_stage_uop_q;
                entries_q[tail_q].src1_ready <= alloc_src1.ready;
                entries_q[tail_q].src1_tag <= alloc_src1.tag;
                entries_q[tail_q].src1_data <= alloc_src1.data;
                entries_q[tail_q].src2_ready <= alloc_src2.ready;
                entries_q[tail_q].src2_tag <= alloc_src2.tag;
                entries_q[tail_q].src2_data <= alloc_src2.data;
                entries_q[tail_q].result <= 32'b0;
                entries_q[tail_q].store_addr <= 32'b0;
                entries_q[tail_q].store_be <= 4'b0;
                entries_q[tail_q].store_data <= 32'b0;
                tail_q <= increment_tag(tail_q);
                if (!decode_stage_uop_q.illegal && decode_stage_uop_q.rd_we &&
                    (decode_stage_uop_q.rd != 5'd0)) begin
                    map_valid_q[decode_stage_uop_q.rd] <= 1'b1;
                    map_tag_q[decode_stage_uop_q.rd] <= tail_q;
                end
                if (!decode_stage_uop_q.illegal &&
                    ((decode_stage_uop_q.kind == OP_BRANCH) ||
                     (decode_stage_uop_q.kind == OP_JUMP))) begin
                    control_pending_q <= 1'b1;
                end
            end

            unique case ({alloc_fire, retire_fire})
                2'b10: count_q <= count_q + 1'b1;
                2'b01: count_q <= count_q - 1'b1;
                default: count_q <= count_q;
            endcase
        end
    end
endmodule
