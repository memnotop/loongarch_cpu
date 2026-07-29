`timescale 1ns / 1ps

module dual_instruction_frontend #(
    parameter integer FIFO_DEPTH = 16,
    parameter integer CACHE_INDEX_BITS = 5,
    parameter logic [31:0] RESET_PC = 32'h8000_0000
) (
    input  logic                      clk,
    input  logic                      rstn,
    input  logic                      flush_valid_i,
    input  logic [31:0]               flush_pc_i,
    input  logic                      invalidate_valid_i,
    input  logic                      invalidate_all_i,
    input  logic                      invalidate_index_i,
    input  logic [31:0]               invalidate_addr_i,
    output logic [31:0]               lookup_addr_o,
    input  logic                      lookup_cacheable_i,
    input  logic                      predictor_update_valid_i,
    input  logic [31:0]               predictor_update_pc_i,
    input  logic [5:0]                predictor_update_history_i,
    input  logic                      predictor_update_taken_i,
    input  logic [31:0]               predictor_update_target_i,
    output logic                      imem_req_valid_o,
    input  logic                      imem_req_ready_i,
    output logic [31:0]               imem_req_addr_o,
    input  logic                      imem_rsp_valid_i,
    input  logic [63:0]               imem_rsp_data_i,
    output newcore_types::fetch_pkt_t slot0_o,
    output newcore_types::fetch_pkt_t slot1_o,
    input  logic [1:0]                consume_i
);
    import newcore_types::*;

    localparam integer FIFO_PTR_W = $clog2(FIFO_DEPTH);
    localparam integer FIFO_BANK_DEPTH = FIFO_DEPTH / 2;
    localparam integer FIFO_BANK_PTR_W = $clog2(FIFO_BANK_DEPTH);
    localparam integer FETCH_PKT_WIDTH = $bits(fetch_pkt_t);
    localparam integer CACHE_LINES = 1 << CACHE_INDEX_BITS;
    localparam integer CACHE_TAG_BITS = 32 - CACHE_INDEX_BITS - 3;
    localparam logic [FIFO_PTR_W:0] FIFO_CAPACITY =
        {1'b1, {FIFO_PTR_W{1'b0}}};
    localparam logic [FIFO_PTR_W:0] FIFO_LOOKUP_RESERVE =
        {{(FIFO_PTR_W-1){1'b0}}, 2'b10};

    (* ram_style = "distributed" *)
    logic [FETCH_PKT_WIDTH-1:0] fifo_even_q [FIFO_BANK_DEPTH-1:0];
    (* ram_style = "distributed" *)
    logic [FETCH_PKT_WIDTH-1:0] fifo_odd_q [FIFO_BANK_DEPTH-1:0];
    logic [FIFO_PTR_W-1:0] fifo_head_q;
    logic [FIFO_PTR_W-1:0] fifo_tail_q;
    logic [FIFO_BANK_PTR_W-1:0] fifo_even_read_index;
    logic [FIFO_BANK_PTR_W-1:0] fifo_odd_read_index;
    logic [FIFO_BANK_PTR_W-1:0] fifo_tail_pair;
    logic [FIFO_BANK_PTR_W-1:0] fifo_tail_next_pair;
    fetch_pkt_t fifo_even_read;
    fetch_pkt_t fifo_odd_read;
    logic [FIFO_PTR_W:0] fifo_count_q;

    logic cache_valid_q [CACHE_LINES-1:0];
    (* ram_style = "distributed" *)
    logic [CACHE_TAG_BITS-1:0] cache_tag_q [CACHE_LINES-1:0];
    (* ram_style = "distributed" *)
    logic [63:0] cache_data_q [CACHE_LINES-1:0];

    logic [31:0] next_pc_q;
    logic [31:0] next_lookup_pc;
    logic lookup_valid_q;
    logic [31:0] lookup_pc_q;
    logic lookup_hit_q;
    logic lookup_cacheable_q;
    logic [63:0] lookup_line_q;
    logic miss_pending_q;
    logic [31:0] miss_pc_q;
    logic miss_epoch_q;
    logic miss_cacheable_q;
    logic epoch_q;

    logic pred_taken0;
    logic pred_taken1;
    logic [31:0] pred_target0;
    logic [31:0] pred_target1;
    logic [5:0] pred_history;
    logic lookup_pred_taken0_q;
    logic lookup_pred_taken1_q;
    logic [31:0] lookup_pred_target0_q;
    logic [31:0] lookup_pred_target1_q;
    logic [5:0] lookup_pred_history_q;
    logic miss_pred_taken0_q;
    logic miss_pred_taken1_q;
    logic [31:0] miss_pred_target0_q;
    logic [31:0] miss_pred_target1_q;
    logic [5:0] miss_pred_history_q;

    logic [CACHE_INDEX_BITS-1:0] next_index;
    logic [CACHE_TAG_BITS-1:0] next_tag;
    logic next_hit;
    logic [63:0] next_line;
    logic [CACHE_INDEX_BITS-1:0] target_index;
    logic [CACHE_TAG_BITS-1:0] target_tag;
    logic target_hit;
    logic [63:0] target_line;
    logic [1:0] lookup_push_count;
    logic [FIFO_PTR_W:0] consume_count_wide;
    logic [FIFO_PTR_W:0] pop_count_wide;
    logic [FIFO_PTR_W:0] push_count_wide;
    logic [FIFO_PTR_W:0] fifo_store_count_wide;
    logic [FIFO_PTR_W:0] fifo_head_advance_wide;
    logic [FIFO_PTR_W:0] stored_push_count_wide;
    logic [FIFO_PTR_W:0] lookup_push_count_wide;
    logic [FIFO_PTR_W:0] fifo_count_after_pop;
    logic lookup_start;
    logic lookup_invalidated;
    logic cache_push;
    logic target_append_candidate;
    logic target_append;
    logic response_push;
    logic [1:0] pop_count;
    logic [1:0] push_count;
    logic [1:0] push_consume_count;
    logic [1:0] stored_push_count;
    fetch_pkt_t push0;
    fetch_pkt_t push1;
    fetch_pkt_t stored_push0;
    fetch_pkt_t stored_push1;
    logic [31:0] lookup_next_pc;
    logic [31:0] push_pc;
    logic [63:0] push_line;
    logic push_pred_taken0;
    logic push_pred_taken1;
    logic [31:0] push_pred_target0;
    logic [31:0] push_pred_target1;
    logic [5:0] push_pred_history;
    integer state_i;

    dual_branch_predictor u_predictor (
        .clk(clk),
        .rstn(rstn),
        .pc0_i(next_lookup_pc),
        .pc1_i({next_lookup_pc[31:3], 3'b100}),
        .taken0_o(pred_taken0),
        .target0_o(pred_target0),
        .taken1_o(pred_taken1),
        .target1_o(pred_target1),
        .history_o(pred_history),
        .update_valid_i(predictor_update_valid_i),
        .update_pc_i(predictor_update_pc_i),
        .update_history_i(predictor_update_history_i),
        .update_taken_i(predictor_update_taken_i),
        .update_target_i(predictor_update_target_i)
    );

    assign next_lookup_pc = target_append
        ? lookup_pred_target0_q + 32'd4
        : next_pc_q;
    assign next_index = next_lookup_pc[CACHE_INDEX_BITS+2:3];
    assign next_tag = next_lookup_pc[31:CACHE_INDEX_BITS+3];
    assign next_hit = cache_valid_q[next_index] && (cache_tag_q[next_index] == next_tag);
    assign next_line = cache_data_q[next_index];
    assign target_index = lookup_pred_target0_q[CACHE_INDEX_BITS+2:3];
    assign target_tag = lookup_pred_target0_q[31:CACHE_INDEX_BITS+3];
    assign target_hit = cache_valid_q[target_index] &&
        (cache_tag_q[target_index] == target_tag);
    assign target_line = cache_data_q[target_index];
    assign consume_count_wide =
        {{(FIFO_PTR_W-1){1'b0}}, consume_i};
    assign pop_count_wide = {{(FIFO_PTR_W-1){1'b0}}, pop_count};
    assign push_count_wide = {{(FIFO_PTR_W-1){1'b0}}, push_count};
    assign fifo_store_count_wide =
        {{(FIFO_PTR_W-1){1'b0}}, (push_count - push_consume_count)};
    assign fifo_head_advance_wide = pop_count_wide +
        {{(FIFO_PTR_W-1){1'b0}}, push_consume_count};
    assign stored_push_count_wide =
        {{(FIFO_PTR_W-1){1'b0}}, stored_push_count};
    assign lookup_push_count_wide =
        {{(FIFO_PTR_W-1){1'b0}}, lookup_push_count};
    assign fifo_count_after_pop = fifo_count_q - pop_count_wide;
    assign lookup_push_count = (lookup_pc_q[2] ||
                                lookup_pred_taken0_q) ? 2'd1 : 2'd2;
    assign target_append_candidate = lookup_valid_q && lookup_hit_q &&
        !lookup_invalidated && !flush_valid_i && lookup_pred_taken0_q &&
        target_hit;
    // Reserve the current hit's maximum push plus two slots for the next
    // lookup. This conservative local credit removes the decode-consume
    // feedback path from next-PC control.
    assign lookup_start = rstn && !flush_valid_i && !miss_pending_q &&
                          (!lookup_valid_q || cache_push) &&
                          ((fifo_count_q +
                            (cache_push ? lookup_push_count_wide : '0)) <=
                           (FIFO_CAPACITY - FIFO_LOOKUP_RESERVE));
    assign lookup_addr_o = next_lookup_pc;
    assign imem_req_valid_o = lookup_valid_q && !lookup_hit_q && !flush_valid_i;
    assign imem_req_addr_o = {lookup_pc_q[31:3], 3'b0};
    assign lookup_invalidated = invalidate_all_i ||
        (invalidate_valid_i &&
         (invalidate_index_i
            ? (lookup_pc_q[CACHE_INDEX_BITS+2:3] ==
               invalidate_addr_i[CACHE_INDEX_BITS+2:3])
            : (lookup_pc_q[31:3] == invalidate_addr_i[31:3])));
    assign cache_push = lookup_valid_q && lookup_hit_q && !lookup_invalidated &&
                        !flush_valid_i &&
                        (fifo_count_q <=
                         (FIFO_CAPACITY - {{(FIFO_PTR_W-1){1'b0}},
                                           lookup_push_count}));
    // The current hit only reserves its own packet count. Target lookahead is
    // opportunistic and must not hold the current branch when a second FIFO
    // slot is unavailable.
    assign target_append = cache_push && target_append_candidate &&
        (fifo_count_q <= (FIFO_CAPACITY - FIFO_LOOKUP_RESERVE));
    assign response_push = imem_rsp_valid_i && miss_pending_q &&
                           (miss_epoch_q == epoch_q) && !flush_valid_i;
    assign fifo_even_read_index =
        fifo_head_q[FIFO_PTR_W-1:1] + fifo_head_q[0];
    assign fifo_odd_read_index = fifo_head_q[FIFO_PTR_W-1:1];
    assign fifo_even_read = fifo_even_q[fifo_even_read_index];
    assign fifo_odd_read = fifo_odd_q[fifo_odd_read_index];
    assign fifo_tail_pair = fifo_tail_q[FIFO_PTR_W-1:1];
    assign fifo_tail_next_pair = fifo_tail_pair + 1'b1;

    always_comb begin
        lookup_next_pc = {next_lookup_pc[31:3] + 29'd1, 3'b0};
        if (pred_taken0) begin
            lookup_next_pc = pred_target0;
        end else if (!next_lookup_pc[2] && pred_taken1) begin
            lookup_next_pc = pred_target1;
        end
    end

    always_comb begin
        pop_count = consume_i;
        if (consume_count_wide > fifo_count_q) begin
            pop_count = fifo_count_q[1:0];
        end
        slot0_o = '0;
        slot1_o = '0;
        if (fifo_count_q != 0) begin
            slot0_o = fifo_head_q[0] ? fifo_odd_read : fifo_even_read;
        end else if (push_count != 0) begin
            slot0_o = push0;
        end
        if (fifo_count_q > 1) begin
            slot1_o = fifo_head_q[0] ? fifo_even_read : fifo_odd_read;
        end else if ((fifo_count_q == 1) && (push_count != 0)) begin
            slot1_o = push0;
        end else if ((fifo_count_q == 0) && (push_count == 2)) begin
            slot1_o = push1;
        end

        push_consume_count = consume_i - pop_count;
        if (push_consume_count > push_count) begin
            push_consume_count = push_count;
        end
        // Always write both packets. If a packet is consumed directly in this
        // cycle, the sequential head/count update skips it, so the write is
        // never visible as a duplicate FIFO entry.
        stored_push_count = push_count;
        stored_push0 = push0;
        stored_push1 = push1;
    end

    always_comb begin
        push_count = 2'b0;
        push0 = '0;
        push1 = '0;
        push_pc = response_push ? miss_pc_q : lookup_pc_q;
        push_line = response_push ? imem_rsp_data_i : lookup_line_q;
        push_pred_taken0 = response_push
            ? miss_pred_taken0_q : lookup_pred_taken0_q;
        push_pred_taken1 = response_push
            ? miss_pred_taken1_q : lookup_pred_taken1_q;
        push_pred_target0 = response_push
            ? miss_pred_target0_q : lookup_pred_target0_q;
        push_pred_target1 = response_push
            ? miss_pred_target1_q : lookup_pred_target1_q;
        push_pred_history = response_push
            ? miss_pred_history_q : lookup_pred_history_q;

        if (cache_push || response_push) begin
            push0.valid = 1'b1;
            push0.pc = push_pc;
            push0.inst = push_pc[2] ? push_line[63:32] : push_line[31:0];
            push0.predicted_taken = push_pred_taken0;
            push0.predicted_target = push_pred_target0;
            push0.predicted_history = push_pred_history;
            push_count = 2'd1;

            if (!push_pc[2] && !push_pred_taken0) begin
                push1.valid = 1'b1;
                push1.pc = push_pc + 32'd4;
                push1.inst = push_line[63:32];
                push1.predicted_taken = push_pred_taken1;
                push1.predicted_target = push_pred_target1;
                push1.predicted_history = push_pred_history;
                push_count = 2'd2;
            end else if (target_append) begin
                push1.valid = 1'b1;
                push1.pc = lookup_pred_target0_q;
                push1.inst = lookup_pred_target0_q[2]
                    ? target_line[63:32]
                    : target_line[31:0];
                push1.predicted_taken = 1'b0;
                push1.predicted_target = 32'b0;
                push1.predicted_history = push_pred_history;
                push_count = 2'd2;
            end
        end
    end

    always_ff @(posedge clk) begin
        if (rstn && !flush_valid_i && (stored_push_count != 0)) begin
            if (fifo_tail_q[0]) begin
                fifo_odd_q[fifo_tail_pair] <= stored_push0;
            end else begin
                fifo_even_q[fifo_tail_pair] <= stored_push0;
            end
            if (stored_push_count == 2) begin
                if (fifo_tail_q[0]) begin
                    fifo_even_q[fifo_tail_next_pair] <= stored_push1;
                end else begin
                    fifo_odd_q[fifo_tail_pair] <= stored_push1;
                end
            end
        end
    end

`ifndef SYNTHESIS
    always_ff @(posedge clk) begin
        if (rstn && !flush_valid_i) begin
            assert (fifo_count_q <= FIFO_CAPACITY)
                else $fatal(1, "frontend FIFO count exceeded capacity");
            assert (fifo_store_count_wide <=
                    (FIFO_CAPACITY - fifo_count_after_pop))
                else $fatal(1, "frontend FIFO push exceeded free capacity");
        end
    end
`endif

    always_ff @(posedge clk) begin
        if (!rstn) begin
            fifo_head_q <= '0;
            fifo_tail_q <= '0;
            fifo_count_q <= '0;
            next_pc_q <= RESET_PC;
            lookup_valid_q <= 1'b0;
            lookup_pc_q <= 32'b0;
            lookup_hit_q <= 1'b0;
            lookup_cacheable_q <= 1'b0;
            lookup_line_q <= 64'b0;
            lookup_pred_taken0_q <= 1'b0;
            lookup_pred_taken1_q <= 1'b0;
            lookup_pred_target0_q <= 32'b0;
            lookup_pred_target1_q <= 32'b0;
            lookup_pred_history_q <= 6'b0;
            miss_pending_q <= 1'b0;
            miss_pc_q <= 32'b0;
            miss_epoch_q <= 1'b0;
            miss_cacheable_q <= 1'b0;
            epoch_q <= 1'b0;
            miss_pred_taken0_q <= 1'b0;
            miss_pred_taken1_q <= 1'b0;
            miss_pred_target0_q <= 32'b0;
            miss_pred_target1_q <= 32'b0;
            miss_pred_history_q <= 6'b0;
            for (state_i = 0; state_i < CACHE_LINES;
                 state_i = state_i + 1) begin
                cache_valid_q[state_i] <= 1'b0;
            end
        end else if (flush_valid_i) begin
            fifo_head_q <= '0;
            fifo_tail_q <= '0;
            fifo_count_q <= '0;
            next_pc_q <= flush_pc_i;
            lookup_valid_q <= 1'b0;
            miss_pending_q <= 1'b0;
            epoch_q <= ~epoch_q;
            if (invalidate_all_i) begin
                for (state_i = 0; state_i < CACHE_LINES;
                     state_i = state_i + 1) begin
                    cache_valid_q[state_i] <= 1'b0;
                end
            end else if (invalidate_valid_i &&
                         (invalidate_index_i ||
                          (cache_tag_q[invalidate_addr_i[CACHE_INDEX_BITS+2:3]] ==
                           invalidate_addr_i[31:CACHE_INDEX_BITS+3]))) begin
                cache_valid_q[invalidate_addr_i[CACHE_INDEX_BITS+2:3]] <= 1'b0;
            end
        end else begin
            if ((pop_count != 0) || (push_consume_count != 0)) begin
                fifo_head_q <= fifo_head_q +
                    fifo_head_advance_wide[FIFO_PTR_W-1:0];
            end
            if (stored_push_count != 0) begin
                fifo_tail_q <= fifo_tail_q + stored_push_count;
            end
            unique case ({fifo_store_count_wide != 0, pop_count != 0})
                2'b10: fifo_count_q <= fifo_count_q + fifo_store_count_wide;
                2'b01: fifo_count_q <= fifo_count_q - pop_count_wide;
                2'b11: fifo_count_q <= fifo_count_q + fifo_store_count_wide -
                                           pop_count_wide;
                default: fifo_count_q <= fifo_count_q;
            endcase

            if (cache_push) begin
                lookup_valid_q <= 1'b0;
            end
            if (lookup_invalidated && lookup_valid_q) begin
                lookup_hit_q <= 1'b0;
            end
            if (imem_req_valid_o && imem_req_ready_i) begin
                miss_pending_q <= 1'b1;
                miss_pc_q <= lookup_pc_q;
                miss_epoch_q <= epoch_q;
                miss_cacheable_q <= lookup_cacheable_q;
                miss_pred_taken0_q <= lookup_pred_taken0_q;
                miss_pred_taken1_q <= lookup_pred_taken1_q;
                miss_pred_target0_q <= lookup_pred_target0_q;
                miss_pred_target1_q <= lookup_pred_target1_q;
                miss_pred_history_q <= lookup_pred_history_q;
                lookup_valid_q <= 1'b0;
            end
            if (imem_rsp_valid_i && miss_pending_q) begin
                miss_pending_q <= 1'b0;
                if ((miss_epoch_q == epoch_q) && miss_cacheable_q) begin
                    cache_valid_q[miss_pc_q[CACHE_INDEX_BITS+2:3]] <= 1'b1;
                    cache_tag_q[miss_pc_q[CACHE_INDEX_BITS+2:3]] <=
                        miss_pc_q[31:CACHE_INDEX_BITS+3];
                    cache_data_q[miss_pc_q[CACHE_INDEX_BITS+2:3]] <=
                        imem_rsp_data_i;
                end
            end

            if (lookup_start) begin
                lookup_valid_q <= 1'b1;
                lookup_pc_q <= next_lookup_pc;
                lookup_hit_q <= lookup_cacheable_i && next_hit;
                lookup_cacheable_q <= lookup_cacheable_i;
                lookup_line_q <= next_line;
                lookup_pred_taken0_q <= pred_taken0;
                lookup_pred_taken1_q <= pred_taken1;
                lookup_pred_target0_q <= pred_target0;
                lookup_pred_target1_q <= pred_target1;
                lookup_pred_history_q <= pred_history;
                next_pc_q <= lookup_next_pc;
            end

            if (invalidate_all_i) begin
                for (state_i = 0; state_i < CACHE_LINES;
                     state_i = state_i + 1) begin
                    cache_valid_q[state_i] <= 1'b0;
                end
            end else if (invalidate_valid_i) begin
                if (invalidate_index_i ||
                    (cache_tag_q[invalidate_addr_i[CACHE_INDEX_BITS+2:3]] ==
                     invalidate_addr_i[31:CACHE_INDEX_BITS+3])) begin
                    cache_valid_q[invalidate_addr_i[CACHE_INDEX_BITS+2:3]] <= 1'b0;
                end
            end
        end
    end
endmodule
