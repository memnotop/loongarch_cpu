`timescale 1ns / 1ps

module instruction_frontend #(
    parameter integer FIFO_DEPTH = 8,
    parameter integer CACHE_INDEX_BITS = 4,
    parameter logic [31:0] RESET_PC = 32'h8000_0000
) (
    input  logic        clk,
    input  logic        rstn,
    input  logic        flush_valid_i,
    input  logic [31:0] flush_pc_i,
    input  logic        invalidate_valid_i,
    input  logic [31:0] invalidate_addr_i,

    output logic        imem_req_valid_o,
    input  logic        imem_req_ready_i,
    output logic [31:0] imem_req_addr_o,
    input  logic        imem_rsp_valid_i,
    input  logic [63:0] imem_rsp_data_i,

    output logic        fetch_valid_o,
    output logic [31:0] fetch_pc_o,
    output logic [31:0] fetch_inst_o,
    input  logic        fetch_ready_i
);
    localparam integer FIFO_PTR_W = (FIFO_DEPTH <= 2) ? 1 : $clog2(FIFO_DEPTH);
    localparam integer CACHE_LINES = 1 << CACHE_INDEX_BITS;
    localparam integer CACHE_TAG_BITS = 32 - CACHE_INDEX_BITS - 3;
    localparam logic [FIFO_PTR_W-1:0] FIFO_LAST = FIFO_PTR_W'(FIFO_DEPTH - 1);

    logic [31:0] fifo_pc_q [FIFO_DEPTH-1:0];
    logic [31:0] fifo_inst_q [FIFO_DEPTH-1:0];
    logic [FIFO_PTR_W-1:0] fifo_head_q;
    logic [FIFO_PTR_W-1:0] fifo_tail_q;
    logic [FIFO_PTR_W:0] fifo_count_q;

    logic        cache_valid_q [CACHE_LINES-1:0];
    logic [CACHE_TAG_BITS-1:0] cache_tag_q [CACHE_LINES-1:0];
    logic [63:0] cache_data_q [CACHE_LINES-1:0];

    logic [31:0] next_pc_q;
    logic        lookup_valid_q;
    logic [31:0] lookup_pc_q;
    logic        lookup_hit_q;
    logic [63:0] lookup_line_q;
    logic        miss_pending_q;
    logic [31:0] miss_pc_q;
    logic        epoch_q;
    logic        miss_epoch_q;

    logic [CACHE_INDEX_BITS-1:0] next_cache_index;
    logic [CACHE_TAG_BITS-1:0] next_cache_tag;
    logic        next_cache_hit;
    logic [63:0] next_cache_line;
    logic [1:0]  next_word_count;
    logic [1:0]  lookup_word_count;
    logic [FIFO_PTR_W:0] next_word_count_ext;
    logic [FIFO_PTR_W:0] lookup_word_count_ext;
    logic [FIFO_PTR_W:0] fifo_space;
    logic        pop_fire;
    logic        cache_fill_fire;
    logic        response_fill_fire;
    logic        lookup_start;
    logic        lookup_invalidating;
    logic [1:0]  push_count;
    logic [31:0] push_pc0;
    logic [31:0] push_pc1;
    logic [31:0] push_inst0;
    logic [31:0] push_inst1;
    logic [31:0] push_next_pc;
    logic [FIFO_PTR_W:0] push_count_ext;
    logic [FIFO_PTR_W-1:0] head_plus1;
    logic [FIFO_PTR_W-1:0] tail_plus1;
    logic [FIFO_PTR_W-1:0] tail_plus2;
    logic [FIFO_PTR_W-1:0] tail_after_push;
    integer i;

    assign next_cache_index = next_pc_q[CACHE_INDEX_BITS+2:3];
    assign next_cache_tag = next_pc_q[31:CACHE_INDEX_BITS+3];
    assign next_cache_hit = cache_valid_q[next_cache_index] &&
                            (cache_tag_q[next_cache_index] == next_cache_tag);
    assign next_cache_line = cache_data_q[next_cache_index];
    assign next_word_count = next_pc_q[2] ? 2'd1 : 2'd2;
    assign lookup_word_count = lookup_pc_q[2] ? 2'd1 : 2'd2;
    assign next_word_count_ext = {{(FIFO_PTR_W-1){1'b0}}, next_word_count};
    assign lookup_word_count_ext = {{(FIFO_PTR_W-1){1'b0}}, lookup_word_count};
    assign fifo_space = FIFO_DEPTH[FIFO_PTR_W:0] - fifo_count_q;
    assign push_count_ext = {{(FIFO_PTR_W-1){1'b0}}, push_count};

    always_comb begin
        head_plus1 = (fifo_head_q == FIFO_LAST) ? '0 : fifo_head_q + 1'b1;
        tail_plus1 = (fifo_tail_q == FIFO_LAST) ? '0 : fifo_tail_q + 1'b1;
        tail_plus2 = (tail_plus1 == FIFO_LAST) ? '0 : tail_plus1 + 1'b1;
        tail_after_push = (push_count == 2) ? tail_plus2 : tail_plus1;
    end

    assign fetch_valid_o = (fifo_count_q != 0);
    assign fetch_pc_o = fifo_pc_q[fifo_head_q];
    assign fetch_inst_o = fifo_inst_q[fifo_head_q];
    assign pop_fire = fetch_valid_o && fetch_ready_i;

    assign lookup_start = rstn && !flush_valid_i && !lookup_valid_q && !miss_pending_q &&
                          (fifo_space >= next_word_count_ext);
    assign imem_req_valid_o = rstn && !flush_valid_i && lookup_valid_q && !lookup_hit_q;
    assign imem_req_addr_o = {lookup_pc_q[31:3], 3'b0};

    assign lookup_invalidating = invalidate_valid_i && lookup_valid_q &&
                                 (lookup_pc_q[31:3] == invalidate_addr_i[31:3]);
    assign cache_fill_fire = !flush_valid_i && lookup_valid_q && lookup_hit_q &&
                             !lookup_invalidating && (fifo_space >= lookup_word_count_ext);
    assign response_fill_fire = imem_rsp_valid_i && miss_pending_q &&
                                (miss_epoch_q == epoch_q) && !flush_valid_i;

    always_comb begin
        push_count = 2'b0;
        push_pc0 = 32'b0;
        push_pc1 = 32'b0;
        push_inst0 = 32'b0;
        push_inst1 = 32'b0;
        push_next_pc = next_pc_q;

        if (cache_fill_fire) begin
            if (lookup_pc_q[2]) begin
                push_count = 2'd1;
                push_pc0 = lookup_pc_q;
                push_inst0 = lookup_line_q[63:32];
                push_next_pc = {lookup_pc_q[31:3] + 29'd1, 3'b0};
            end else begin
                push_count = 2'd2;
                push_pc0 = lookup_pc_q;
                push_inst0 = lookup_line_q[31:0];
                push_pc1 = lookup_pc_q + 32'd4;
                push_inst1 = lookup_line_q[63:32];
                push_next_pc = lookup_pc_q + 32'd8;
            end
        end else if (response_fill_fire) begin
            if (miss_pc_q[2]) begin
                push_count = 2'd1;
                push_pc0 = miss_pc_q;
                push_inst0 = imem_rsp_data_i[63:32];
                push_next_pc = {miss_pc_q[31:3] + 29'd1, 3'b0};
            end else begin
                push_count = 2'd2;
                push_pc0 = miss_pc_q;
                push_inst0 = imem_rsp_data_i[31:0];
                push_pc1 = miss_pc_q + 32'd4;
                push_inst1 = imem_rsp_data_i[63:32];
                push_next_pc = miss_pc_q + 32'd8;
            end
        end
    end

    always_ff @(posedge clk) begin
        if (!rstn) begin
            fifo_head_q <= '0;
            fifo_tail_q <= '0;
            fifo_count_q <= '0;
            next_pc_q <= RESET_PC;
            lookup_valid_q <= 1'b0;
            lookup_pc_q <= 32'b0;
            lookup_hit_q <= 1'b0;
            lookup_line_q <= 64'b0;
            miss_pending_q <= 1'b0;
            miss_pc_q <= 32'b0;
            epoch_q <= 1'b0;
            miss_epoch_q <= 1'b0;
            for (i = 0; i < CACHE_LINES; i = i + 1) begin
                cache_valid_q[i] <= 1'b0;
                cache_tag_q[i] <= '0;
                cache_data_q[i] <= 64'b0;
            end
        end else begin
            if (flush_valid_i) begin
                fifo_head_q <= '0;
                fifo_tail_q <= '0;
                fifo_count_q <= '0;
                next_pc_q <= flush_pc_i;
                lookup_valid_q <= 1'b0;
                epoch_q <= ~epoch_q;
            end else begin
                if (pop_fire) begin
                    fifo_head_q <= head_plus1;
                end
                if (push_count != 0) begin
                    fifo_pc_q[fifo_tail_q] <= push_pc0;
                    fifo_inst_q[fifo_tail_q] <= push_inst0;
                    if (push_count == 2) begin
                        fifo_pc_q[tail_plus1] <= push_pc1;
                        fifo_inst_q[tail_plus1] <= push_inst1;
                    end
                    fifo_tail_q <= tail_after_push;
                    next_pc_q <= push_next_pc;
                end

                unique case ({push_count != 0, pop_fire})
                    2'b10: fifo_count_q <= fifo_count_q + push_count_ext;
                    2'b01: fifo_count_q <= fifo_count_q - 1'b1;
                    2'b11: fifo_count_q <= fifo_count_q + push_count_ext - 1'b1;
                    default: fifo_count_q <= fifo_count_q;
                endcase
            end

            if (lookup_start) begin
                lookup_valid_q <= 1'b1;
                lookup_pc_q <= next_pc_q;
                lookup_hit_q <= next_cache_hit;
                lookup_line_q <= next_cache_line;
            end
            if (cache_fill_fire) begin
                lookup_valid_q <= 1'b0;
            end

            if (imem_req_valid_o && imem_req_ready_i) begin
                miss_pending_q <= 1'b1;
                miss_pc_q <= lookup_pc_q;
                miss_epoch_q <= epoch_q;
                lookup_valid_q <= 1'b0;
            end
            if (imem_rsp_valid_i && miss_pending_q) begin
                miss_pending_q <= 1'b0;
                cache_valid_q[miss_pc_q[CACHE_INDEX_BITS+2:3]] <= 1'b1;
                cache_tag_q[miss_pc_q[CACHE_INDEX_BITS+2:3]] <=
                    miss_pc_q[31:CACHE_INDEX_BITS+3];
                cache_data_q[miss_pc_q[CACHE_INDEX_BITS+2:3]] <= imem_rsp_data_i;
            end

            if (invalidate_valid_i &&
                cache_valid_q[invalidate_addr_i[CACHE_INDEX_BITS+2:3]] &&
                (cache_tag_q[invalidate_addr_i[CACHE_INDEX_BITS+2:3]] ==
                 invalidate_addr_i[31:CACHE_INDEX_BITS+3])) begin
                cache_valid_q[invalidate_addr_i[CACHE_INDEX_BITS+2:3]] <= 1'b0;
            end
            if (lookup_invalidating) begin
                lookup_hit_q <= 1'b0;
            end
        end
    end
endmodule
