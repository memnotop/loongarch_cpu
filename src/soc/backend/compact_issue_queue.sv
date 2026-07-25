`timescale 1ns / 1ps

module compact_issue_queue #(
    parameter integer DEPTH = 4,
    parameter integer TAG_WIDTH = 5,
    parameter integer ROB_INDEX_WIDTH = 4,
    parameter logic BYPASS_EXEC0_WAKE = 1'b1,
    parameter logic BYPASS_EXEC1_WAKE = 1'b1,
    parameter logic BYPASS_MEMORY_WAKE = 1'b1,
    parameter logic BYPASS_MUL_WAKE = 1'b1,
    parameter logic ENABLE_DEPENDENCY_FOLLOW = 1'b0,
    parameter logic ENABLE_WAKE1_LOAD_HINT = 1'b0,
    parameter logic PRECOMPUTE_EFFECTIVE_ADDR = 1'b0,
    parameter logic USE_AGE_MATRIX = 1'b0,
    parameter logic DUAL_DISPATCH_AGE_MATRIX = 1'b0,
    parameter logic ORDER_BY_AGE = 1'b1,
    parameter logic STRICT_AGE_ORDER = 1'b0
) (
    input  logic                       clk,
    input  logic                       rstn,

    input  logic [1:0]                 retire_count_i,
    input  logic                       flush_valid_i,
    input  logic [ROB_INDEX_WIDTH:0]   flush_age_i,

    input  logic                       dispatch0_valid_i,
    input  logic [TAG_WIDTH-1:0]       dispatch0_tag_i,
    input  logic [ROB_INDEX_WIDTH:0]   dispatch0_age_i,
    input  newcore_types::uop_t        dispatch0_uop_i,
    input  logic                       dispatch0_src1_ready_i,
    input  logic [TAG_WIDTH-1:0]       dispatch0_src1_tag_i,
    input  logic [31:0]                dispatch0_src1_data_i,
    input  logic                       dispatch0_src2_ready_i,
    input  logic [TAG_WIDTH-1:0]       dispatch0_src2_tag_i,
    input  logic [31:0]                dispatch0_src2_data_i,

    input  logic                       dispatch1_valid_i,
    input  logic [TAG_WIDTH-1:0]       dispatch1_tag_i,
    input  logic [ROB_INDEX_WIDTH:0]   dispatch1_age_i,
    input  newcore_types::uop_t        dispatch1_uop_i,
    input  logic                       dispatch1_src1_ready_i,
    input  logic [TAG_WIDTH-1:0]       dispatch1_src1_tag_i,
    input  logic [31:0]                dispatch1_src1_data_i,
    input  logic                       dispatch1_src2_ready_i,
    input  logic [TAG_WIDTH-1:0]       dispatch1_src2_tag_i,
    input  logic [31:0]                dispatch1_src2_data_i,
    output logic [1:0]                 dispatch_capacity_o,
    output logic                       empty_o,

    input  logic                       wake0_valid_i,
    input  logic [TAG_WIDTH-1:0]       wake0_tag_i,
    input  logic [31:0]                wake0_data_i,
    input  logic                       wake1_valid_i,
    input  logic [TAG_WIDTH-1:0]       wake1_tag_i,
    input  logic [31:0]                wake1_data_i,
    input  logic                       wake2_valid_i,
    input  logic [TAG_WIDTH-1:0]       wake2_tag_i,
    input  logic [31:0]                wake2_data_i,
    input  logic                       wake3_valid_i,
    input  logic [TAG_WIDTH-1:0]       wake3_tag_i,
    input  logic [31:0]                wake3_data_i,
    input  logic                       address_hint_valid_i,
    input  logic [TAG_WIDTH-1:0]       address_hint_tag_i,
    output logic                       issue_valid_o,
    input  logic                       issue_ready_i,
    output logic [TAG_WIDTH-1:0]       issue_tag_o,
    output newcore_types::uop_t        issue_uop_o,
    output logic [31:0]                issue_src1_o,
    output logic [31:0]                issue_src2_o,
    output logic [31:0]                issue_effective_addr_o,
    output logic [ROB_INDEX_WIDTH:0]   issue_age_o,
    output logic                       issue_writes_o,
    output logic                       issue_short_writes_o,
    // Marks a candidate made ready by the EX1 wake in this cycle.
    output logic                       issue_wake1_dependency_o,
    output logic                       waiting_valid_o,
    input  logic                       waiting_ready_i,
    output logic [TAG_WIDTH-1:0]       waiting_tag_o,
    output newcore_types::uop_t        waiting_uop_o,
    output logic [TAG_WIDTH-1:0]       waiting_src1_tag_o,
    output logic [ROB_INDEX_WIDTH:0]   waiting_age_o,
    output logic                       wake1_zero_word_load_o,
    output logic                       address_hint_zero_word_load_o,

    input  logic                       reserve_search_valid_i,
    input  logic [TAG_WIDTH-1:0]       reserve_search_tag_i,
    input  logic                       follow_wake0_valid_i,
    input  logic [TAG_WIDTH-1:0]       follow_wake0_tag_i,
    input  logic [31:0]                follow_wake0_data_i,
    input  logic                       follow_wake1_valid_i,
    input  logic [TAG_WIDTH-1:0]       follow_wake1_tag_i,
    input  logic [31:0]                follow_wake1_data_i,

    output logic                       follow_valid_o,
    input  logic                       follow_ready_i,
    output logic [TAG_WIDTH-1:0]       follow_tag_o,
    output logic [ROB_INDEX_WIDTH:0]   follow_age_o,
    output newcore_types::uop_t        follow_uop_o,
    output logic [31:0]                follow_src1_o,
    output logic [31:0]                follow_src2_o
);
    import newcore_types::*;

    localparam integer SLOT_WIDTH = $clog2(DEPTH);
    typedef struct packed {
        logic                 valid;
        logic [TAG_WIDTH-1:0] tag;
        logic [ROB_INDEX_WIDTH:0] age;
        uop_t                 uop;
        logic                 src1_ready;
        logic [TAG_WIDTH-1:0] src1_tag;
        logic [31:0]          src1_data;
        logic                 src2_ready;
        logic [TAG_WIDTH-1:0] src2_tag;
        logic [31:0]          src2_data;
    } queue_entry_t;

    typedef struct packed {
        logic                       valid;
        logic [SLOT_WIDTH-1:0]      slot;
        logic [ROB_INDEX_WIDTH:0]   age;
    } issue_choice_t;

    queue_entry_t entries_q [DEPTH-1:0];
    logic         src1_ready_now [DEPTH-1:0];
    logic         src2_ready_now [DEPTH-1:0];
    logic [31:0]  src1_data_now [DEPTH-1:0];
    logic [31:0]  src2_data_now [DEPTH-1:0];
    logic [31:0]  effective_addr_now [DEPTH-1:0];
    logic         wake0_src1_match [DEPTH-1:0];
    logic         wake0_src2_match [DEPTH-1:0];
    logic         wake1_src1_match [DEPTH-1:0];
    logic         wake1_src2_match [DEPTH-1:0];
    logic         wake2_src1_match [DEPTH-1:0];
    logic         wake2_src2_match [DEPTH-1:0];
    logic         wake3_src1_match [DEPTH-1:0];
    logic         wake3_src2_match [DEPTH-1:0];
    logic [ROB_INDEX_WIDTH:0] entry_age [DEPTH-1:0];
    logic [5:0]               older_pair_q;
    logic [DEPTH-1:0]         oldest_ready;
    logic [DEPTH-1:0]         oldest_entry_matrix;
    logic [DEPTH-1:0]         dispatch0_to_slot;
    logic [DEPTH-1:0]         dispatch1_to_slot;

    logic [SLOT_WIDTH-1:0] issue_slot;
    logic [SLOT_WIDTH-1:0] dispatch0_slot;
    logic [SLOT_WIDTH-1:0] dispatch1_slot;
    logic [SLOT_WIDTH-1:0] dispatch1_target;
    logic                  issue_fire;
    logic                  waiting_fire;
    logic [SLOT_WIDTH-1:0] waiting_slot;
    logic                  reserve_valid_q;
    logic [SLOT_WIDTH-1:0] reserve_slot_q;
    logic                  reserve_missing_src2_q;
    logic [TAG_WIDTH-1:0]  reserve_dependency_tag_q;
    logic                  reserve_wake0_match;
    logic                  reserve_wake1_match;
    logic                  reserve_wake_match;
    logic                  reserve_flush_kill;
    logic                  follow_fire;
    logic                  reserve_match [DEPTH-1:0];
    logic                  reserve_candidate_valid;
    logic [SLOT_WIDTH-1:0] reserve_candidate_slot;
    issue_choice_t         choice0;
    issue_choice_t         choice1;
    issue_choice_t         choice2;
    issue_choice_t         choice3;
    issue_choice_t         choice01;
    issue_choice_t         choice23;
    issue_choice_t         issue_choice;
    issue_choice_t         entry_choice0;
    issue_choice_t         entry_choice1;
    issue_choice_t         entry_choice2;
    issue_choice_t         entry_choice3;
    issue_choice_t         entry_choice01;
    issue_choice_t         entry_choice23;
    issue_choice_t         oldest_entry_choice;
    issue_choice_t         waiting_choice0;
    issue_choice_t         waiting_choice1;
    issue_choice_t         waiting_choice2;
    issue_choice_t         waiting_choice3;
    issue_choice_t         waiting_match_choice0;
    issue_choice_t         waiting_match_choice1;
    issue_choice_t         waiting_match_choice2;
    issue_choice_t         waiting_match_choice3;
    issue_choice_t         waiting_choice01;
    issue_choice_t         waiting_choice23;
    issue_choice_t         waiting_match_choice01;
    issue_choice_t         waiting_match_choice23;
    issue_choice_t         waiting_match_choice;
    issue_choice_t         waiting_choice;
    integer                available_slots;
    integer                wake_slot;
    integer                reserve_scan;
    integer                free_slot;
    integer                state_slot;
    integer                hint_slot;
    integer                dispatch_mark_slot;

    function automatic logic [ROB_INDEX_WIDTH:0] age_after_retire(
        input logic [ROB_INDEX_WIDTH:0] age,
        input logic [1:0] retired
    );
        logic [ROB_INDEX_WIDTH:0] retired_wide;
        begin
            retired_wide = '0;
            retired_wide[1:0] = retired;
            age_after_retire = age - retired_wide;
        end
    endfunction

    function automatic logic pair_after_dual_dispatch(
        input logic old_value,
        input logic left_valid,
        input logic left_dispatch0,
        input logic left_dispatch1,
        input logic right_dispatch0,
        input logic right_dispatch1
    );
        logic left_new;
        logic right_new;
        begin
            left_new = left_dispatch0 || left_dispatch1;
            right_new = right_dispatch0 || right_dispatch1;
            if (!left_new && !right_new) begin
                pair_after_dual_dispatch = old_value;
            end else if (left_new && right_new) begin
                pair_after_dual_dispatch = left_dispatch0 && right_dispatch1;
            end else if (left_new) begin
                pair_after_dual_dispatch = 1'b0;
            end else begin
                pair_after_dual_dispatch = left_valid;
            end
        end
    endfunction

    function automatic issue_choice_t prefer_choice(
        input issue_choice_t left,
        input issue_choice_t right
    );
        begin
            if (!left.valid) begin
                prefer_choice = right;
            end else if (!right.valid) begin
                prefer_choice = left;
            end else if (ORDER_BY_AGE) begin
                prefer_choice = (left.age <= right.age) ? left : right;
            end else begin
                prefer_choice = (left.slot <= right.slot) ? left : right;
            end
        end
    endfunction

    // This sideband is a non-owning memory hint. It deliberately OR-reduces
    // matching slots without entering the age-ordered issue selection tree.
    always_comb begin
        wake1_zero_word_load_o = 1'b0;
        address_hint_zero_word_load_o = 1'b0;
        for (hint_slot = 0; hint_slot < DEPTH; hint_slot = hint_slot + 1) begin
            if (ENABLE_WAKE1_LOAD_HINT && wake1_valid_i &&
                entries_q[hint_slot].valid &&
                !entries_q[hint_slot].src1_ready &&
                entries_q[hint_slot].src2_ready &&
                (entries_q[hint_slot].src1_tag == wake1_tag_i) &&
                (entries_q[hint_slot].uop.kind == OP_LOAD) &&
                (entries_q[hint_slot].uop.mem == MEM_LD_W) &&
                (entries_q[hint_slot].uop.imm == 32'b0)) begin
                wake1_zero_word_load_o = 1'b1;
            end
            if (address_hint_valid_i && entries_q[hint_slot].valid &&
                !entries_q[hint_slot].src1_ready &&
                entries_q[hint_slot].src2_ready &&
                (entries_q[hint_slot].src1_tag == address_hint_tag_i) &&
                (entries_q[hint_slot].uop.kind == OP_LOAD) &&
                (entries_q[hint_slot].uop.mem == MEM_LD_W) &&
                (entries_q[hint_slot].uop.imm == 32'b0)) begin
                address_hint_zero_word_load_o = 1'b1;
            end
        end
    end

    always_comb begin
        for (wake_slot = 0; wake_slot < DEPTH;
             wake_slot = wake_slot + 1) begin
            wake0_src1_match[wake_slot] = wake0_valid_i &&
                (entries_q[wake_slot].src1_tag == wake0_tag_i);
            wake0_src2_match[wake_slot] = wake0_valid_i &&
                (entries_q[wake_slot].src2_tag == wake0_tag_i);
            wake1_src1_match[wake_slot] = wake1_valid_i &&
                (entries_q[wake_slot].src1_tag == wake1_tag_i);
            wake1_src2_match[wake_slot] = wake1_valid_i &&
                (entries_q[wake_slot].src2_tag == wake1_tag_i);
            wake2_src1_match[wake_slot] = wake2_valid_i &&
                (entries_q[wake_slot].src1_tag == wake2_tag_i);
            wake2_src2_match[wake_slot] = wake2_valid_i &&
                (entries_q[wake_slot].src2_tag == wake2_tag_i);
            wake3_src1_match[wake_slot] = wake3_valid_i &&
                (entries_q[wake_slot].src1_tag == wake3_tag_i);
            wake3_src2_match[wake_slot] = wake3_valid_i &&
                (entries_q[wake_slot].src2_tag == wake3_tag_i);
            src1_ready_now[wake_slot] = entries_q[wake_slot].src1_ready;
            src1_data_now[wake_slot] = entries_q[wake_slot].src1_data;
            if (!entries_q[wake_slot].src1_ready) begin
                if (BYPASS_EXEC0_WAKE &&
                    wake0_src1_match[wake_slot]) begin
                    src1_ready_now[wake_slot] = 1'b1;
                    src1_data_now[wake_slot] = wake0_data_i;
                end else if (BYPASS_EXEC1_WAKE &&
                             wake1_src1_match[wake_slot]) begin
                    src1_ready_now[wake_slot] = 1'b1;
                    src1_data_now[wake_slot] = wake1_data_i;
                end else if (BYPASS_MEMORY_WAKE &&
                             wake2_src1_match[wake_slot]) begin
                    src1_ready_now[wake_slot] = 1'b1;
                    src1_data_now[wake_slot] = wake2_data_i;
                end else if (BYPASS_MUL_WAKE &&
                             wake3_src1_match[wake_slot]) begin
                    src1_ready_now[wake_slot] = 1'b1;
                    src1_data_now[wake_slot] = wake3_data_i;
                end
            end

            src2_ready_now[wake_slot] = entries_q[wake_slot].src2_ready;
            src2_data_now[wake_slot] = entries_q[wake_slot].src2_data;
            if (!entries_q[wake_slot].src2_ready) begin
                if (BYPASS_EXEC0_WAKE &&
                    wake0_src2_match[wake_slot]) begin
                    src2_ready_now[wake_slot] = 1'b1;
                    src2_data_now[wake_slot] = wake0_data_i;
                end else if (BYPASS_EXEC1_WAKE &&
                             wake1_src2_match[wake_slot]) begin
                    src2_ready_now[wake_slot] = 1'b1;
                    src2_data_now[wake_slot] = wake1_data_i;
                end else if (BYPASS_MEMORY_WAKE &&
                             wake2_src2_match[wake_slot]) begin
                    src2_ready_now[wake_slot] = 1'b1;
                    src2_data_now[wake_slot] = wake2_data_i;
                end else if (BYPASS_MUL_WAKE &&
                             wake3_src2_match[wake_slot]) begin
                    src2_ready_now[wake_slot] = 1'b1;
                    src2_data_now[wake_slot] = wake3_data_i;
                end
            end
            entry_age[wake_slot] = entries_q[wake_slot].age;
            effective_addr_now[wake_slot] = PRECOMPUTE_EFFECTIVE_ADDR
                ? src1_data_now[wake_slot] + entries_q[wake_slot].uop.imm
                : 32'b0;
        end
    end

    always_comb begin
        choice0.valid = entries_q[0].valid &&
                        !(reserve_valid_q && (reserve_slot_q == 0)) &&
                        src1_ready_now[0] && src2_ready_now[0];
        choice0.slot = 'd0;
        choice0.age = entry_age[0];
        choice1.valid = entries_q[1].valid &&
                        !(reserve_valid_q && (reserve_slot_q == 1)) &&
                        src1_ready_now[1] && src2_ready_now[1];
        choice1.slot = 'd1;
        choice1.age = entry_age[1];
        choice2.valid = entries_q[2].valid &&
                        !(reserve_valid_q && (reserve_slot_q == 2)) &&
                        src1_ready_now[2] && src2_ready_now[2];
        choice2.slot = 'd2;
        choice2.age = entry_age[2];
        choice3.valid = entries_q[3].valid &&
                        !(reserve_valid_q && (reserve_slot_q == 3)) &&
                        src1_ready_now[3] && src2_ready_now[3];
        choice3.slot = 'd3;
        choice3.age = entry_age[3];

        oldest_ready[0] = choice0.valid &&
            (!choice1.valid || older_pair_q[0]) &&
            (!choice2.valid || older_pair_q[1]) &&
            (!choice3.valid || older_pair_q[2]);
        oldest_ready[1] = choice1.valid &&
            (!choice0.valid || !older_pair_q[0]) &&
            (!choice2.valid || older_pair_q[3]) &&
            (!choice3.valid || older_pair_q[4]);
        oldest_ready[2] = choice2.valid &&
            (!choice0.valid || !older_pair_q[1]) &&
            (!choice1.valid || !older_pair_q[3]) &&
            (!choice3.valid || older_pair_q[5]);
        oldest_ready[3] = choice3.valid &&
            (!choice0.valid || !older_pair_q[2]) &&
            (!choice1.valid || !older_pair_q[4]) &&
            (!choice2.valid || !older_pair_q[5]);

        choice01 = prefer_choice(choice0, choice1);
        choice23 = prefer_choice(choice2, choice3);
        entry_choice0 = choice0;
        entry_choice0.valid = entries_q[0].valid;
        entry_choice1 = choice1;
        entry_choice1.valid = entries_q[1].valid;
        entry_choice2 = choice2;
        entry_choice2.valid = entries_q[2].valid;
        entry_choice3 = choice3;
        entry_choice3.valid = entries_q[3].valid;
        entry_choice01 = prefer_choice(entry_choice0, entry_choice1);
        entry_choice23 = prefer_choice(entry_choice2, entry_choice3);
        oldest_entry_choice = prefer_choice(
            entry_choice01,
            entry_choice23
        );
        oldest_entry_matrix[0] = entry_choice0.valid &&
            (!entry_choice1.valid || older_pair_q[0]) &&
            (!entry_choice2.valid || older_pair_q[1]) &&
            (!entry_choice3.valid || older_pair_q[2]);
        oldest_entry_matrix[1] = entry_choice1.valid &&
            (!entry_choice0.valid || !older_pair_q[0]) &&
            (!entry_choice2.valid || older_pair_q[3]) &&
            (!entry_choice3.valid || older_pair_q[4]);
        oldest_entry_matrix[2] = entry_choice2.valid &&
            (!entry_choice0.valid || !older_pair_q[1]) &&
            (!entry_choice1.valid || !older_pair_q[3]) &&
            (!entry_choice3.valid || older_pair_q[5]);
        oldest_entry_matrix[3] = entry_choice3.valid &&
            (!entry_choice0.valid || !older_pair_q[2]) &&
            (!entry_choice1.valid || !older_pair_q[4]) &&
            (!entry_choice2.valid || !older_pair_q[5]);
        if (STRICT_AGE_ORDER) begin
            if (DUAL_DISPATCH_AGE_MATRIX) begin
                if (oldest_entry_matrix[0]) begin
                    issue_choice = choice0;
                end else if (oldest_entry_matrix[1]) begin
                    issue_choice = choice1;
                end else if (oldest_entry_matrix[2]) begin
                    issue_choice = choice2;
                end else begin
                    issue_choice = choice3;
                    issue_choice.valid = oldest_entry_matrix[3] &&
                        choice3.valid;
                end
            end else begin
                issue_choice = oldest_entry_choice;
                unique case (oldest_entry_choice.slot)
                    2'd0: issue_choice.valid = choice0.valid;
                    2'd1: issue_choice.valid = choice1.valid;
                    2'd2: issue_choice.valid = choice2.valid;
                    default: issue_choice.valid = choice3.valid;
                endcase
            end
        end else if (USE_AGE_MATRIX) begin
            if (oldest_ready[0]) begin
                issue_choice = choice0;
            end else if (oldest_ready[1]) begin
                issue_choice = choice1;
            end else if (oldest_ready[2]) begin
                issue_choice = choice2;
            end else begin
                issue_choice = choice3;
                issue_choice.valid = oldest_ready[3];
            end
        end else begin
            issue_choice = prefer_choice(choice01, choice23);
        end
        issue_valid_o = issue_choice.valid;
        issue_slot = issue_choice.slot;
        issue_age_o = issue_valid_o
            ? issue_choice.age
            : {ROB_INDEX_WIDTH + 1{1'b1}};

        issue_tag_o = '0;
        issue_uop_o = '0;
        issue_src1_o = 32'b0;
        issue_src2_o = 32'b0;
        issue_effective_addr_o = 32'b0;
        issue_writes_o = 1'b0;
        issue_short_writes_o = 1'b0;
        issue_wake1_dependency_o = 1'b0;
        if (issue_valid_o) begin
            issue_tag_o = entries_q[issue_slot].tag;
            issue_uop_o = entries_q[issue_slot].uop;
            issue_src1_o = src1_data_now[issue_slot];
            issue_src2_o = src2_data_now[issue_slot];
            issue_effective_addr_o = effective_addr_now[issue_slot];
            issue_writes_o = entries_q[issue_slot].uop.rd_we &&
                (entries_q[issue_slot].uop.rd != 5'd0);
            issue_short_writes_o = issue_writes_o &&
                (entries_q[issue_slot].uop.kind != OP_LOAD);
            issue_wake1_dependency_o =
                (!entries_q[issue_slot].src1_ready &&
                 wake1_src1_match[issue_slot]) ||
                (!entries_q[issue_slot].src2_ready &&
                 wake1_src2_match[issue_slot]);
        end

    end

    always_comb begin
        waiting_choice0.valid = entries_q[0].valid &&
                                !(reserve_valid_q && (reserve_slot_q == 0)) &&
                                !entries_q[0].src1_ready &&
                                entries_q[0].src2_ready;
        waiting_choice0.slot = 'd0;
        waiting_choice0.age = entry_age[0];
        waiting_choice1.valid = entries_q[1].valid &&
                                !(reserve_valid_q && (reserve_slot_q == 1)) &&
                                !entries_q[1].src1_ready &&
                                entries_q[1].src2_ready;
        waiting_choice1.slot = 'd1;
        waiting_choice1.age = entry_age[1];
        waiting_choice2.valid = entries_q[2].valid &&
                                !(reserve_valid_q && (reserve_slot_q == 2)) &&
                                !entries_q[2].src1_ready &&
                                entries_q[2].src2_ready;
        waiting_choice2.slot = 'd2;
        waiting_choice2.age = entry_age[2];
        waiting_choice3.valid = entries_q[3].valid &&
                                !(reserve_valid_q && (reserve_slot_q == 3)) &&
                                !entries_q[3].src1_ready &&
                                entries_q[3].src2_ready;
        waiting_choice3.slot = 'd3;
        waiting_choice3.age = entry_age[3];

        // Expose a source that can consume the current EX wake before fallback.
        waiting_match_choice0 = waiting_choice0;
        waiting_match_choice0.valid = waiting_choice0.valid &&
            (wake0_src1_match[0] || wake1_src1_match[0]);
        waiting_match_choice1 = waiting_choice1;
        waiting_match_choice1.valid = waiting_choice1.valid &&
            (wake0_src1_match[1] || wake1_src1_match[1]);
        waiting_match_choice2 = waiting_choice2;
        waiting_match_choice2.valid = waiting_choice2.valid &&
            (wake0_src1_match[2] || wake1_src1_match[2]);
        waiting_match_choice3 = waiting_choice3;
        waiting_match_choice3.valid = waiting_choice3.valid &&
            (wake0_src1_match[3] || wake1_src1_match[3]);

        waiting_choice01 = prefer_choice(waiting_choice0, waiting_choice1);
        waiting_choice23 = prefer_choice(waiting_choice2, waiting_choice3);
        waiting_match_choice01 = prefer_choice(
            waiting_match_choice0,
            waiting_match_choice1
        );
        waiting_match_choice23 = prefer_choice(
            waiting_match_choice2,
            waiting_match_choice3
        );
        waiting_match_choice = prefer_choice(
            waiting_match_choice01,
            waiting_match_choice23
        );
        if (STRICT_AGE_ORDER) begin
            if (DUAL_DISPATCH_AGE_MATRIX) begin
                if (oldest_entry_matrix[0]) begin
                    waiting_choice = waiting_choice0;
                end else if (oldest_entry_matrix[1]) begin
                    waiting_choice = waiting_choice1;
                end else if (oldest_entry_matrix[2]) begin
                    waiting_choice = waiting_choice2;
                end else begin
                    waiting_choice = waiting_choice3;
                    waiting_choice.valid = oldest_entry_matrix[3] &&
                        waiting_choice3.valid;
                end
            end else begin
                waiting_choice = oldest_entry_choice;
                unique case (oldest_entry_choice.slot)
                    2'd0: waiting_choice.valid = waiting_choice0.valid;
                    2'd1: waiting_choice.valid = waiting_choice1.valid;
                    2'd2: waiting_choice.valid = waiting_choice2.valid;
                    default: waiting_choice.valid = waiting_choice3.valid;
                endcase
            end
        end else begin
            waiting_choice = waiting_match_choice.valid
                ? waiting_match_choice
                : prefer_choice(waiting_choice01, waiting_choice23);
        end
        waiting_valid_o = waiting_choice.valid;
        waiting_slot = waiting_choice.slot;
        waiting_age_o = waiting_valid_o
            ? waiting_choice.age
            : {ROB_INDEX_WIDTH + 1{1'b1}};
        waiting_tag_o = '0;
        waiting_uop_o = '0;
        waiting_src1_tag_o = '0;
        if (waiting_valid_o) begin
            waiting_tag_o = entries_q[waiting_slot].tag;
            waiting_uop_o = entries_q[waiting_slot].uop;
            waiting_src1_tag_o = entries_q[waiting_slot].src1_tag;
        end
    end

    always_comb begin
        for (reserve_scan = 0; reserve_scan < DEPTH;
             reserve_scan = reserve_scan + 1) begin
            reserve_match[reserve_scan] = ENABLE_DEPENDENCY_FOLLOW &&
                reserve_search_valid_i && !reserve_valid_q &&
                entries_q[reserve_scan].valid &&
                ((!entries_q[reserve_scan].src1_ready &&
                  entries_q[reserve_scan].src2_ready &&
                  (entries_q[reserve_scan].src1_tag == reserve_search_tag_i)) ||
                 (entries_q[reserve_scan].src1_ready &&
                  !entries_q[reserve_scan].src2_ready &&
                 (entries_q[reserve_scan].src2_tag == reserve_search_tag_i)));
        end
        reserve_candidate_valid = reserve_match[0] || reserve_match[1] ||
                                  reserve_match[2] || reserve_match[3];
        if (reserve_match[0]) begin
            reserve_candidate_slot = 'd0;
        end else if (reserve_match[1]) begin
            reserve_candidate_slot = 'd1;
        end else if (reserve_match[2]) begin
            reserve_candidate_slot = 'd2;
        end else begin
            reserve_candidate_slot = 'd3;
        end
    end

    assign reserve_wake0_match = ENABLE_DEPENDENCY_FOLLOW &&
        reserve_valid_q && follow_wake0_valid_i &&
        (follow_wake0_tag_i == reserve_dependency_tag_q);
    assign reserve_wake1_match = ENABLE_DEPENDENCY_FOLLOW &&
        reserve_valid_q && follow_wake1_valid_i &&
        (follow_wake1_tag_i == reserve_dependency_tag_q);
    assign reserve_wake_match = reserve_wake0_match || reserve_wake1_match;
    assign reserve_flush_kill = reserve_valid_q && flush_valid_i &&
        (entry_age[reserve_slot_q] > flush_age_i);
    assign follow_valid_o = reserve_wake_match;
    assign follow_fire = follow_valid_o && follow_ready_i && !flush_valid_i;

    always_comb begin
        follow_tag_o = '0;
        follow_age_o = '0;
        follow_uop_o = '0;
        follow_src1_o = 32'b0;
        follow_src2_o = 32'b0;
        if (reserve_valid_q) begin
            follow_tag_o = entries_q[reserve_slot_q].tag;
            follow_age_o = entries_q[reserve_slot_q].age;
            follow_uop_o = entries_q[reserve_slot_q].uop;
            follow_src1_o = reserve_missing_src2_q
                ? entries_q[reserve_slot_q].src1_data
                : reserve_wake0_match
                    ? follow_wake0_data_i
                    : follow_wake1_data_i;
            follow_src2_o = reserve_missing_src2_q
                ? reserve_wake0_match
                    ? follow_wake0_data_i
                    : follow_wake1_data_i
                : entries_q[reserve_slot_q].src2_data;
        end
    end

    assign issue_fire = issue_valid_o && issue_ready_i && !flush_valid_i;
    assign waiting_fire = waiting_valid_o && waiting_ready_i && !flush_valid_i;
    assign dispatch1_target = dispatch0_valid_i
        ? dispatch1_slot
        : dispatch0_slot;

    always_comb begin
        for (dispatch_mark_slot = 0; dispatch_mark_slot < DEPTH;
             dispatch_mark_slot = dispatch_mark_slot + 1) begin
            dispatch0_to_slot[dispatch_mark_slot] = dispatch0_valid_i &&
                (dispatch0_slot == dispatch_mark_slot[SLOT_WIDTH-1:0]);
            dispatch1_to_slot[dispatch_mark_slot] = dispatch1_valid_i &&
                (dispatch1_target == dispatch_mark_slot[SLOT_WIDTH-1:0]);
        end
    end

    always_comb begin
        available_slots = 0;
        dispatch0_slot = '0;
        dispatch1_slot = '0;
        for (free_slot = 0; free_slot < DEPTH;
             free_slot = free_slot + 1) begin
            if (!entries_q[free_slot].valid) begin
                if (available_slots == 0) begin
                    dispatch0_slot = free_slot[SLOT_WIDTH-1:0];
                end else if (available_slots == 1) begin
                    dispatch1_slot = free_slot[SLOT_WIDTH-1:0];
                end
                available_slots = available_slots + 1;
            end
        end
        if (available_slots >= 2) begin
            dispatch_capacity_o = 2'd2;
        end else begin
            dispatch_capacity_o = available_slots[1:0];
        end
        empty_o = (available_slots == DEPTH) && !reserve_valid_q;
    end

    always_ff @(posedge clk) begin
        if (!rstn) begin
            reserve_valid_q <= 1'b0;
            reserve_slot_q <= '0;
            reserve_missing_src2_q <= 1'b0;
            reserve_dependency_tag_q <= '0;
            older_pair_q <= '0;
            for (state_slot = 0; state_slot < DEPTH;
                 state_slot = state_slot + 1) begin
                entries_q[state_slot] <= '0;
            end
        end else begin
            // ALU queues retain the compact single-dispatch update. The strict
            // load queue uses the dual-dispatch relation update below.
            if (USE_AGE_MATRIX &&
                (dispatch0_valid_i || dispatch1_valid_i)) begin
                if (DUAL_DISPATCH_AGE_MATRIX) begin
                    older_pair_q[0] <= pair_after_dual_dispatch(
                        older_pair_q[0], entries_q[0].valid,
                        dispatch0_to_slot[0], dispatch1_to_slot[0],
                        dispatch0_to_slot[1], dispatch1_to_slot[1]
                    );
                    older_pair_q[1] <= pair_after_dual_dispatch(
                        older_pair_q[1], entries_q[0].valid,
                        dispatch0_to_slot[0], dispatch1_to_slot[0],
                        dispatch0_to_slot[2], dispatch1_to_slot[2]
                    );
                    older_pair_q[2] <= pair_after_dual_dispatch(
                        older_pair_q[2], entries_q[0].valid,
                        dispatch0_to_slot[0], dispatch1_to_slot[0],
                        dispatch0_to_slot[3], dispatch1_to_slot[3]
                    );
                    older_pair_q[3] <= pair_after_dual_dispatch(
                        older_pair_q[3], entries_q[1].valid,
                        dispatch0_to_slot[1], dispatch1_to_slot[1],
                        dispatch0_to_slot[2], dispatch1_to_slot[2]
                    );
                    older_pair_q[4] <= pair_after_dual_dispatch(
                        older_pair_q[4], entries_q[1].valid,
                        dispatch0_to_slot[1], dispatch1_to_slot[1],
                        dispatch0_to_slot[3], dispatch1_to_slot[3]
                    );
                    older_pair_q[5] <= pair_after_dual_dispatch(
                        older_pair_q[5], entries_q[2].valid,
                        dispatch0_to_slot[2], dispatch1_to_slot[2],
                        dispatch0_to_slot[3], dispatch1_to_slot[3]
                    );
                end else begin
                    case (dispatch0_valid_i
                            ? dispatch0_slot
                            : dispatch1_target)
                        2'd0: begin
                            older_pair_q[0] <= 1'b0;
                            older_pair_q[1] <= 1'b0;
                            older_pair_q[2] <= 1'b0;
                        end
                        2'd1: begin
                            older_pair_q[0] <= entries_q[0].valid;
                            older_pair_q[3] <= 1'b0;
                            older_pair_q[4] <= 1'b0;
                        end
                        2'd2: begin
                            older_pair_q[1] <= entries_q[0].valid;
                            older_pair_q[3] <= entries_q[1].valid;
                            older_pair_q[5] <= 1'b0;
                        end
                        default: begin
                            older_pair_q[2] <= entries_q[0].valid;
                            older_pair_q[4] <= entries_q[1].valid;
                            older_pair_q[5] <= entries_q[2].valid;
                        end
                    endcase
                end
            end
            for (state_slot = 0; state_slot < DEPTH;
                 state_slot = state_slot + 1) begin
                if (entries_q[state_slot].valid) begin
                    if (retire_count_i != 0) begin
                        entries_q[state_slot].age <=
                            age_after_retire(
                                entries_q[state_slot].age,
                                retire_count_i
                            );
                    end
                    if (!entries_q[state_slot].src1_ready) begin
                        if (wake0_src1_match[state_slot]) begin
                            entries_q[state_slot].src1_ready <= 1'b1;
                            entries_q[state_slot].src1_data <= wake0_data_i;
                        end else if (wake1_src1_match[state_slot]) begin
                            entries_q[state_slot].src1_ready <= 1'b1;
                            entries_q[state_slot].src1_data <= wake1_data_i;
                        end else if (wake2_src1_match[state_slot]) begin
                            entries_q[state_slot].src1_ready <= 1'b1;
                            entries_q[state_slot].src1_data <= wake2_data_i;
                        end else if (wake3_src1_match[state_slot]) begin
                            entries_q[state_slot].src1_ready <= 1'b1;
                            entries_q[state_slot].src1_data <= wake3_data_i;
                        end
                    end
                    if (!entries_q[state_slot].src2_ready) begin
                        if (wake0_src2_match[state_slot]) begin
                            entries_q[state_slot].src2_ready <= 1'b1;
                            entries_q[state_slot].src2_data <= wake0_data_i;
                        end else if (wake1_src2_match[state_slot]) begin
                            entries_q[state_slot].src2_ready <= 1'b1;
                            entries_q[state_slot].src2_data <= wake1_data_i;
                        end else if (wake2_src2_match[state_slot]) begin
                            entries_q[state_slot].src2_ready <= 1'b1;
                            entries_q[state_slot].src2_data <= wake2_data_i;
                        end else if (wake3_src2_match[state_slot]) begin
                            entries_q[state_slot].src2_ready <= 1'b1;
                            entries_q[state_slot].src2_data <= wake3_data_i;
                        end
                    end
                end
            end

            if (issue_fire) begin
                entries_q[issue_slot].valid <= 1'b0;
            end
            if (waiting_fire) begin
                entries_q[waiting_slot].valid <= 1'b0;
            end
            if (follow_fire) begin
                entries_q[reserve_slot_q].valid <= 1'b0;
            end

            if (dispatch0_valid_i) begin
                entries_q[dispatch0_slot].valid <= 1'b1;
                entries_q[dispatch0_slot].tag <= dispatch0_tag_i;
                entries_q[dispatch0_slot].age <= dispatch0_age_i;
                entries_q[dispatch0_slot].uop <= dispatch0_uop_i;
                entries_q[dispatch0_slot].src1_ready <= dispatch0_src1_ready_i;
                entries_q[dispatch0_slot].src1_tag <= dispatch0_src1_tag_i;
                entries_q[dispatch0_slot].src1_data <= dispatch0_src1_data_i;
                entries_q[dispatch0_slot].src2_ready <= dispatch0_src2_ready_i;
                entries_q[dispatch0_slot].src2_tag <= dispatch0_src2_tag_i;
                entries_q[dispatch0_slot].src2_data <= dispatch0_src2_data_i;
            end
            if (dispatch1_valid_i) begin
                entries_q[dispatch1_target].valid <= 1'b1;
                entries_q[dispatch1_target].tag <= dispatch1_tag_i;
                entries_q[dispatch1_target].age <= dispatch1_age_i;
                entries_q[dispatch1_target].uop <= dispatch1_uop_i;
                entries_q[dispatch1_target].src1_ready <= dispatch1_src1_ready_i;
                entries_q[dispatch1_target].src1_tag <= dispatch1_src1_tag_i;
                entries_q[dispatch1_target].src1_data <= dispatch1_src1_data_i;
                entries_q[dispatch1_target].src2_ready <= dispatch1_src2_ready_i;
                entries_q[dispatch1_target].src2_tag <= dispatch1_src2_tag_i;
                entries_q[dispatch1_target].src2_data <= dispatch1_src2_data_i;
            end

            if (flush_valid_i) begin
                for (state_slot = 0; state_slot < DEPTH;
                    state_slot = state_slot + 1) begin
                    if (entries_q[state_slot].valid &&
                        (entry_age[state_slot] > flush_age_i)) begin
                        entries_q[state_slot].valid <= 1'b0;
                    end
                end
            end

            if (reserve_wake_match || reserve_flush_kill) begin
                reserve_valid_q <= 1'b0;
            end
            if (reserve_candidate_valid &&
                !flush_valid_i) begin
                reserve_valid_q <= 1'b1;
                reserve_slot_q <= reserve_candidate_slot;
                reserve_missing_src2_q <=
                    entries_q[reserve_candidate_slot].src1_ready;
                reserve_dependency_tag_q <= reserve_search_tag_i;
            end
        end
    end

endmodule
