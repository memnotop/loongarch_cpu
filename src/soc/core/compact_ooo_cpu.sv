`timescale 1ns / 1ps

module compact_ooo_cpu #(
    parameter integer ROB_DEPTH = 16,
    parameter integer ICACHE_INDEX_BITS = 5,
    parameter integer DCACHE_INDEX_BITS = 14,
    parameter integer STORE_BUFFER_DEPTH = 4,
    parameter logic [31:0] RESET_PC = 32'h8000_0000,
    parameter logic [31:0] RESET_CRMD = 32'h0000_0008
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
    output logic [4:0]  data_req_tag_o,
    input  logic        data_rsp_valid_i,
    input  logic [31:0] data_rsp_rdata_i,
    output logic        ext_early_read_valid_o,
    output logic [31:0] ext_early_read_addr_o,
    output logic [4:0]  ext_early_read_tag_o,

    output logic        trace0_valid_o,
    output logic [4:0]  trace0_rd_o,
    output logic [31:0] trace0_data_o,
    output logic        trace1_valid_o,
    output logic [4:0]  trace1_rd_o,
    output logic [31:0] trace1_data_o,

    output logic        branch_debug_valid_o,
    output logic [31:0] branch_debug_pc_o,
    output logic [31:0] branch_debug_lhs_o,
    output logic [31:0] branch_debug_rhs_o,
    output logic        branch_debug_taken_o
);
    import newcore_types::*;

    localparam integer ROB_INDEX_WIDTH = $clog2(ROB_DEPTH);
    localparam integer ROB_TAG_WIDTH = ROB_INDEX_WIDTH + 1;
    localparam integer ALU_QUEUE_DEPTH = 4;
    localparam integer LOAD_QUEUE_DEPTH = 4;
    localparam integer SPECIAL_QUEUE_DEPTH = 4;
    localparam integer STORE_ORDER_DEPTH = 4;
    localparam integer MUL_PIPE_LATENCY = 3;
    localparam logic [ROB_INDEX_WIDTH-1:0] LAST_ROB_INDEX =
        {ROB_INDEX_WIDTH{1'b1}};

    typedef logic [ROB_INDEX_WIDTH-1:0] rob_index_t;
    typedef logic [ROB_TAG_WIDTH-1:0] rob_tag_t;
    typedef logic [ROB_INDEX_WIDTH:0] rob_age_t;

    typedef struct packed {
        logic        ready;
        rob_tag_t    tag;
        logic [31:0] data;
    } source_t;

    typedef struct packed {
        logic        valid;
        rob_tag_t    tag;
        rob_age_t    age;
        uop_t        uop;
        source_t     src1;
        source_t     src2;
    } alu_dispatch_entry_t;

    typedef struct packed {
        logic        valid;
        logic        done;
        rob_tag_t    id;
        rob_age_t    age;
        uop_t        uop;
        logic [31:0] result;
    } rob_entry_t;

    rob_entry_t rob_q [ROB_DEPTH-1:0];
    logic [31:0] regs_q [31:0];
    logic        rat_valid_q [31:0];
    rob_tag_t    rat_tag_q [31:0];
    logic        slot_epoch_q [ROB_DEPTH-1:0];
    rob_index_t  head_q;
    rob_index_t  tail_q;
    logic [ROB_INDEX_WIDTH:0] count_q;

    logic        checkpoint_valid_q;
    rob_tag_t    checkpoint_branch_id_q;
    logic        checkpoint_rat_valid_q [31:0];
    rob_tag_t    checkpoint_rat_tag_q [31:0];
    logic        checkpoint_capture_valid [31:0];
    rob_tag_t    checkpoint_capture_tag [31:0];
    logic        checkpoint_cleanup0_valid_q;
    logic [4:0]  checkpoint_cleanup0_rd_q;
    rob_tag_t    checkpoint_cleanup0_tag_q;
    logic        checkpoint_cleanup1_valid_q;
    logic [4:0]  checkpoint_cleanup1_rd_q;
    rob_tag_t    checkpoint_cleanup1_tag_q;
    logic        control_pending_q;
    logic        serial_pending_q;

    fetch_pkt_t fetch0;
    fetch_pkt_t fetch1;
    uop_t frontend_decode0;
    uop_t frontend_decode1;
    logic frontend_decode0_direct_b_exact;
    uop_t decode0;
    uop_t decode1;
    logic decode0_direct_b_exact;
    logic decode_pair_direct_target;
    logic decode0_direct_b_safe;
    logic decode0_use_rj;
    logic [4:0] decode0_rj;
    logic decode0_use_rk;
    logic [4:0] decode0_rk;
    logic decode1_use_rj;
    logic [4:0] decode1_rj;
    logic decode1_use_rk;
    logic [4:0] decode1_rk;
    logic [1:0] frontend_consume;
    logic       frontend_flush;
    logic [31:0] frontend_flush_pc;
    logic       frontend_imem_req_valid;
    logic       frontend_imem_req_ready;
    logic [31:0] frontend_imem_req_addr;
    logic [31:0] frontend_lookup_addr;
    addr_attr_t inst_lookup_attr;
    addr_attr_t inst_addr_attr;

    logic       predictor_update_valid;
    logic [31:0] predictor_update_pc;
    logic [5:0] predictor_update_history;
    logic       predictor_update_taken;
    logic [31:0] predictor_update_target;

    logic [31:0] crmd;
    logic [31:0] dmw0;
    logic [31:0] dmw1;
    logic        system_valid;
    logic        system_ready;
    logic [31:0] system_result;
    logic        system_state_change;
    logic        system_icache_invalidate;
    logic        system_icache_invalidate_all;
    logic        system_icache_invalidate_index;
    logic [31:0] system_icache_invalidate_addr;
    logic        system_dcache_invalidate;
    logic        system_dcache_invalidate_all;
    logic [31:0] system_dcache_invalidate_addr;
    logic        system_recovery_valid_q;
    logic [31:0] system_recovery_pc_q;
    logic        system_dcache_only_cacop;
    logic        decode0_dcache_only_cacop;
    logic [31:0] system_src1_q;
    logic [31:0] system_src2_q;

    logic        icache_invalidate;
    logic        icache_invalidate_all;
    logic        icache_invalidate_index;
    logic [31:0] icache_invalidate_addr;
    logic        dcache_invalidate;
    logic        dcache_invalidate_all;
    logic [31:0] dcache_invalidate_addr;

    logic [1:0] alloc_count;
    logic       alloc0_fire;
    logic       alloc1_fire;
    rob_index_t alloc0_index;
    rob_index_t alloc1_index;
    rob_tag_t   alloc0_id;
    rob_tag_t   alloc1_id;
    rob_age_t   alloc0_age;
    rob_age_t   alloc1_age;
    source_t    alloc0_src1;
    source_t    alloc0_src2;
    source_t    alloc1_src1;
    source_t    alloc1_src2;
    logic       alloc0_control;
    logic       alloc1_control;
    logic       alloc0_direct_b;
    logic       allocate_branch;
    rob_tag_t   allocated_branch_id;

    rob_index_t head1_index;
    rob_entry_t head0_entry;
    rob_entry_t head1_entry;
    logic       retire0_base_ready;
    logic       retire1_base_ready;
    logic       retire0_fire;
    logic       retire1_fire;
    logic [1:0] retire_count;
    logic       retire0_store;
    logic       retire1_store;
    logic       retire0_system;
    logic       retire0_cache_match;
    logic       retire1_cache_match;
    logic [31:0] retire0_value;
    logic [31:0] retire1_value;

    logic       mem_store_valid;
    logic       mem_store_ready;
    logic [31:0] mem_store_addr;
    addr_target_e mem_store_target;
    logic [3:0] mem_store_be;
    logic [31:0] mem_store_data;
    logic       mem_store_cacheable;
    logic       mem_store_empty;
    logic       mem_store_lane_empty;
    logic       mem_load_ready;
    logic       mem_load_done;
    logic [31:0] mem_load_done_data;
    logic       mem_load_launch;
    logic       mem_load_track;
    logic       mem_guard_valid_q;
    logic       mem_guard_discard_q;
    rob_tag_t   mem_guard_tag_q;
    rob_age_t   mem_guard_age_q;
    logic       mem_guard_writes_q;
    logic       mem_guard_fill_q;
    logic [31:0] mem_guard_addr_q;
    logic       mem_completion_fresh;
    logic       mem_wb_valid;
    rob_tag_t   mem_wb_tag;
    logic [31:0] mem_wb_data;
    logic       load_completion_fresh;
    logic       load_completion_writes;

    logic       cache_result_valid_q;
    rob_tag_t   cache_result_tag_q;
    rob_age_t   cache_result_age_q;
    logic       cache_result_writes_q;
    logic [31:0] cache_result_data_q;

    // EX0 keeps a side-effect-free payload offer separate from the slot
    // handshake.  Queue pops and architectural state use issue0_fire below;
    // the ALU operand registers may preload from the offer while EX0 is held.
    logic       issue0_offer_valid;
    logic       issue0_offer_from_load;
    logic       issue0_offer_from_special;
    logic       issue0_offer_from_alu0;
    logic       issue0_offer_from_alu1;
    logic       issue0_valid;
    logic       issue1_valid;
    rob_tag_t   issue0_id;
    rob_tag_t   issue1_id;
    rob_age_t   issue1_age;
    rob_index_t issue0_index;
    rob_index_t issue1_index;
    uop_t       issue0_uop;
    uop_t       issue1_uop;
    logic       issue0_fire;
    logic       issue1_fire;
    logic       issue0_to_exec;
    logic       issue0_writes;
    logic       issue0_short_writes;
    logic [31:0] issue0_src1_now;
    logic [31:0] issue0_src2_now;
    logic [31:0] load_candidate_effective_addr;
    logic [31:0] load_candidate_memory_addr;
    logic       load_candidate_cacheable;
    logic       load_prep_valid_q;
    rob_tag_t   load_prep_id_q;
    uop_t       load_prep_uop_q;
    logic [31:0] load_prep_memory_addr_q;
    logic       load_prep_cacheable_q;
    rob_age_t   load_prep_age_q;
    logic       load_prep_fill;
    logic       load_prep_consume;
    logic       load_prep_kill;
    logic       load_prep_replace_ready;
    logic       load_wait_valid;
    logic       load_wait_ready;
    rob_tag_t   load_wait_tag;
    uop_t       load_wait_uop;
    rob_tag_t   load_wait_src1_tag;
    logic [ROB_INDEX_WIDTH:0] load_wait_age;
    logic       load_fast1_match;
    logic       load_fast_chain_match;
    logic       load_fast_zero_word;
    logic       load_early_word_wake1;
    logic       load_early_word_chain;
    logic       load_fast_valid;
    logic       load_fast_owns_candidate;
    logic [31:0] load_fast_src1;
    logic [31:0] load_fast1_effective_addr;
    logic [31:0] load_fast1_memory_addr;
    logic [31:0] load_fast1_zero_memory_addr;
    logic [31:0] load_fast_chain_effective_addr;
    logic [31:0] load_fast_chain_memory_addr;
    logic [31:0] load_fast_effective_addr;
    logic [31:0] load_fast_memory_addr;
    logic       load_fast_cacheable;
    logic       load_exec_candidate_valid;
    logic       load_exec_candidate_from_fast;
    rob_tag_t   load_exec_candidate_tag;
    uop_t       load_exec_candidate_uop;
    logic [31:0] load_exec_candidate_src1;
    logic [31:0] load_exec_candidate_memory_addr;
    logic       load_exec_candidate_cacheable;
    logic [ROB_INDEX_WIDTH:0] load_exec_candidate_age;
    logic [31:0] issue0_load_memory_addr;
    logic       issue0_load_cacheable;
    logic       issue0_load_cache_hit;
    logic [31:0] issue0_load_cache_data;
    logic       issue0_load_fast_lookup;
    logic [31:0] issue1_src1_now;
    logic [31:0] issue1_src2_now;
    logic       issue1_from_reserved_follow;
    // Keep the global execution-slot accept predicate physically local. It
    // drives queue issue enables and memory/control guards on every cycle.
    (* max_fanout = 32 *) logic exec0_accept;
    logic       exec1_accept;

    logic       alloc0_is_alu;
    logic       alloc1_is_alu;
    logic       alloc0_is_load;
    logic       alloc1_is_load;
    logic       alloc0_is_special;
    logic       alloc1_is_special;
    logic       alloc0_is_store;
    logic       alloc1_is_store;
    logic       alloc0_alu_bank;
    logic       alloc1_alu_bank;
    logic       slot0_resource_ready;
    logic       pair_resource_ready;
    logic [1:0] pair_load_count;
    logic [1:0] pair_special_count;
    logic [1:0] pair_store_count;

    logic [1:0] alu0_queue_capacity;
    logic [1:0] alu1_queue_capacity;
    logic [1:0] load_dispatch_capacity;
    logic [1:0] special_dispatch_capacity;
    logic [1:0] store_order_capacity;
    logic       store_order_empty;
    logic       alu0_queue_empty;
    logic       alu1_queue_empty;
    logic       load_queue_empty;
    logic       special_queue_empty;
    logic       alu0_dispatch_valid;
    logic       alu1_dispatch_valid;
    rob_tag_t   alu0_dispatch_tag;
    rob_tag_t   alu1_dispatch_tag;
    rob_age_t   alu0_dispatch_age;
    rob_age_t   alu1_dispatch_age;
    uop_t       alu0_dispatch_uop;
    uop_t       alu1_dispatch_uop;
    source_t    alu0_dispatch_src1;
    source_t    alu0_dispatch_src2;
    source_t    alu1_dispatch_src1;
    source_t    alu1_dispatch_src2;
    alu_dispatch_entry_t alu0_dispatch_q;
    alu_dispatch_entry_t alu1_dispatch_q;
    source_t    alu0_dispatch_src1_now;
    source_t    alu0_dispatch_src2_now;
    source_t    alu1_dispatch_src1_now;
    source_t    alu1_dispatch_src2_now;
    logic       alu0_dispatch_ready;
    logic       alu1_dispatch_ready;
    logic       alu0_dispatch_to_queue;
    logic       alu1_dispatch_to_queue;
    source_t    alloc0_direct_src1;
    source_t    alloc0_direct_src2;
    source_t    alloc1_direct_src1;
    source_t    alloc1_direct_src2;
    // Direct ALU-pair issue deliberately excludes same-cycle wake buses.
    // This keeps cache/EX completion tags off the allocation-to-EX path;
    // such operands remain in the normal queue until the next cycle.
    source_t    alloc0_pair_src1;
    source_t    alloc0_pair_src2;
    source_t    alloc1_pair_src1;
    source_t    alloc1_pair_src2;
    rob_age_t   alloc0_direct_issue_age;
    rob_age_t   alloc1_direct_issue_age;
    logic       store_alu_direct_issue;
    (* max_fanout = 16 *) logic alu_control_direct_issue;
    logic       alu_pair_direct_issue;
    logic       alu0_dispatch_direct_issue;
    logic       alu1_dispatch_direct_issue;
    rob_age_t   alu0_dispatch_queue_age;
    rob_age_t   alu1_dispatch_queue_age;
    logic       alu0_dispatch_flush_kill;
    logic       alu1_dispatch_flush_kill;

    logic       alu0_candidate_valid;
    logic       alu1_candidate_valid;
    logic       load_candidate_valid;
    logic       special_candidate_valid;
    rob_tag_t   alu0_candidate_tag;
    rob_tag_t   alu1_candidate_tag;
    rob_tag_t   load_candidate_tag;
    rob_tag_t   special_candidate_tag;
    uop_t       alu0_candidate_uop;
    uop_t       alu1_candidate_uop;
    uop_t       load_candidate_uop;
    uop_t       special_candidate_uop;
    logic [31:0] alu0_candidate_src1;
    logic [31:0] alu0_candidate_src2;
    logic [31:0] alu1_candidate_src1;
    logic [31:0] alu1_candidate_src2;
    logic [31:0] load_candidate_src1;
    logic [31:0] load_candidate_src2;
    logic [31:0] special_candidate_src1;
    logic [31:0] special_candidate_src2;
    rob_age_t   alu0_candidate_age;
    rob_age_t   alu1_candidate_age;
    rob_age_t   load_candidate_age;
    rob_age_t   special_candidate_age;
    logic       alu0_issue_ready;
    logic       alu1_issue_ready;
    logic       alu0_candidate_wake1_dependency;
    logic       alu1_candidate_wake1_dependency;
    logic       alu0_candidate_writes;
    logic       alu1_candidate_writes;
    logic       alu0_candidate_short_writes;
    logic       alu1_candidate_short_writes;
    logic       load_candidate_writes;
    logic       load_candidate_short_writes;
    logic       special_candidate_writes;
    logic       special_candidate_short_writes;
    logic       alu0_chain_source_eligible;
    logic       alu1_chain_source_eligible;
    logic       chain_source0_valid;
    rob_tag_t   chain_source0_tag;
    logic [31:0] chain_source0_xor;
    logic       chain_source1_valid;
    rob_tag_t   chain_source1_tag;
    logic [31:0] chain_source1_xor;
    logic [31:0] chain_capture0_base;
    logic [31:0] chain_capture1_base;
    rob_tag_t   chain_capture0_dependency;
    rob_tag_t   chain_capture1_dependency;
    logic       chain_capture0_and;
    logic       chain_capture0_shift2;
    logic       chain_capture0_add;
    logic       chain_capture1_and;
    logic       chain_capture1_shift2;
    logic       chain_capture1_add;
    logic       chain_ext_early_read;
    logic       chain_preview_launch_valid;
    rob_tag_t   chain_preview_launch_tag;
    logic [31:0] chain_preview_launch_addr;
    logic       chain_preview_valid_q;
    rob_tag_t   chain_preview_tag_q;
    logic [31:0] chain_preview_addr_q;
    logic [31:0] chain_preview_memory_addr;
    logic       chain_preview_fresh;
    logic       chain_preview_consume;
    logic       load_follow_watch_valid_q;
    rob_tag_t   load_follow_watch_tag_q;
    rob_age_t   load_follow_watch_age_q;
    logic       load_follow_search_valid;
    rob_tag_t   load_follow_search_tag;
    logic       follow_search_valid;
    rob_tag_t   follow_search_tag;
    logic       alu0_follow_valid;
    logic       alu1_follow_valid;
    logic       alu0_follow_ready;
    logic       alu1_follow_ready;
    rob_tag_t   alu0_follow_tag;
    rob_tag_t   alu1_follow_tag;
    rob_age_t   alu0_follow_age;
    rob_age_t   alu1_follow_age;
    uop_t       alu0_follow_uop;
    uop_t       alu1_follow_uop;
    logic [31:0] alu0_follow_src1;
    logic [31:0] alu0_follow_src2;
    logic [31:0] alu1_follow_src1;
    logic [31:0] alu1_follow_src2;
    logic       reserved_follow_valid;
    rob_tag_t   reserved_follow_tag;
    rob_age_t   reserved_follow_age;
    uop_t       reserved_follow_uop;
    logic [31:0] reserved_follow_src1;
    logic [31:0] reserved_follow_src2;
    logic       reserved_follow_fire;
    logic       load_issue_ready;
    logic       special_issue_ready;
    logic       exec0_load_order_ready;
    logic       exec0_load_order_ready_q;
    logic       store_order_query_issue;
    logic       store_order_query_retry;
    rob_age_t   store_order_query_age;
    logic [31:0] store_order_query_addr;
    logic       store_order_query_permitted;
    logic       store_order_query_ready;
    logic       store_order_query_chain_ready;
    logic       store_order_query_exec1_ready;
    logic       store_order_candidate_ready;
    logic       store_retire_query_valid;
    rob_tag_t   store_retire_query_tag;
    logic       store_retire_ready;
    logic [31:0] store_retire_addr;
    addr_target_e store_retire_target;
    logic       store_retire_cacheable;
    logic [3:0] store_retire_be;
    logic [31:0] store_retire_data;
    logic       store_order_retire_valid;
    rob_tag_t   store_order_retire_tag;
    logic       load_candidate_eligible;
    logic       special_candidate_eligible;
    logic       mul_candidate_eligible;
    logic       choose_load_candidate;
    logic       load_exec_select;
    logic       alu_primary_is_queue0;
    logic       alu_exec0_fallback_valid;
    logic       alu_exec0_fallback_is_queue0;
    logic       alu_secondary_exec0_eligible;

    (* max_fanout = 32 *) logic exec0_valid_q;
    logic       exec0_writes_q;
    logic       exec0_short_writes_q;
    (* keep = "true" *) logic exec0_alu0_wake_valid_q;
    (* keep = "true" *) logic exec0_alu1_wake_valid_q;
    rob_tag_t   exec0_id_q;
    rob_age_t   exec0_age_q;
    uop_t       exec0_uop_q;
    logic [31:0] exec0_src1_q;
    logic [31:0] exec0_src2_q;
    logic [31:0] exec0_memory_addr_q;
    addr_target_e exec0_memory_target_q;
    logic       exec0_memory_cacheable_q;
    logic       exec0_cache_hit_q;
    logic [31:0] exec0_cache_data_q;
    logic       exec0_cache_order_blocked_q;
    logic       exec0_fast_cache_lookup_q;
    logic       exec0_registered_cache_usable;
    logic       exec1_valid_q;
    logic       exec1_writes_q;
    (* keep = "true" *) logic exec1_load_wake_valid_q;
    rob_tag_t   exec1_id_q;
    rob_age_t   exec1_age_q;
    uop_t       exec1_uop_q;
    logic [31:0] exec1_src1_q;
    logic [31:0] exec1_src2_q;

    logic [31:0] exec0_alu_lhs_q;
    logic [31:0] exec0_alu_rhs_q;
    logic [31:0] exec0_alu_result;
    logic [31:0] exec1_alu_lhs_q;
    logic [31:0] exec1_alu_rhs_q;
    logic [31:0] exec1_alu_result;
    logic [31:0] exec0_memory_addr;
    logic       exec0_finish;
    logic       exec0_cache_usable;
    logic       exec0_fast_cache_response;
    logic       exec0_fast_cache_hit;
    logic [31:0] exec0_cache_data;
    logic       cache_load_finish;
    logic       cache_rob_complete;
    logic       cache_retire_bypass;
    logic       exec1_finish;
    logic       exec0_done_valid;
    logic       exec1_done_valid;
    // EX0 wakes several distributed queues in the same cycle. Bound the
    // physical fanout so synthesis may place local copies of the result cone.
    (* max_fanout = 22 *) logic [31:0] exec0_result;
    logic [31:0] exec1_result;
    logic       exec0_wb_valid;
    logic       exec1_wb_valid;

    logic       dcache_lookup_valid;
    logic       dcache_lookup_hit;
    logic [31:0] dcache_lookup_data;
    logic       dcache_ready;
    logic       dcache_lookup_release;
    logic       dcache_lookup_fast_start;

    logic       mul_ready;
    logic       mul_issue_fire;
    logic       mul_early_valid;
    rob_tag_t   mul_early_tag;
    logic [31:0] mul_early_data;
    logic       mul_preview_valid;
    rob_tag_t   mul_preview_tag;
    rob_tag_t   mul_preview_wake_tag;
    logic [31:0] mul_preview_data;
    logic       mul_out_valid;
    rob_tag_t   mul_out_tag;
    logic [31:0] mul_out_data;
    logic [MUL_PIPE_LATENCY-1:0] mul_guard_valid_q;
    rob_tag_t   mul_guard_tag_q [MUL_PIPE_LATENCY-1:0];
    rob_age_t   mul_guard_age_q [MUL_PIPE_LATENCY-1:0];
    logic       mul_early_fresh;
    logic       mul_preview_fresh;
    logic       mul_completion_fresh;
    logic       mul_wake_valid;

    logic       branch_complete;
    logic       direct_b_complete_q;
    logic [31:0] direct_b_pc_q;
    logic [5:0] direct_b_history_q;
    logic [31:0] direct_b_target_q;
    logic       branch_actual_taken;
    logic [31:0] branch_actual_target;
    logic [31:0] branch_next_pc;
    logic       branch_mispredict_now;
    logic       branch_mispredict;
    (* max_fanout = 32 *) logic branch_recovery_valid_q;
    rob_tag_t   branch_recovery_id_q;
    logic [31:0] branch_recovery_pc_q;
    logic       branch_recovery_rd_we_q;
    logic [4:0] branch_recovery_rd_q;
    logic [ROB_INDEX_WIDTH:0] branch_keep_count;
    rob_age_t   branch_age;
    rob_index_t branch_index;

    integer i;
    integer capture_index;
    integer mul_stage;

    function automatic rob_index_t increment_index(input rob_index_t base);
        if (base == LAST_ROB_INDEX) begin
            increment_index = '0;
        end else begin
            increment_index = base + 1'b1;
        end
    endfunction

    function automatic rob_index_t add_index(
        input rob_index_t base,
        input logic [1:0] amount
    );
        rob_index_t value;
        begin
            value = base;
            if (amount != 0) begin
                value = increment_index(value);
            end
            if (amount == 2) begin
                value = increment_index(value);
            end
            add_index = value;
        end
    endfunction

    function automatic rob_age_t age_after_retire(
        input rob_age_t age,
        input logic [1:0] retired
    );
        rob_age_t retired_wide;
        begin
            retired_wide = '0;
            retired_wide[1:0] = retired;
            age_after_retire = age - retired_wide;
        end
    endfunction

    function automatic rob_index_t index_at_age(input integer age);
        rob_index_t offset;
        begin
            offset = age[ROB_INDEX_WIDTH-1:0];
            index_at_age = head_q + offset;
        end
    endfunction

    function automatic logic is_control(input uop_t uop);
        is_control = (uop.kind == OP_BRANCH) || (uop.kind == OP_JUMP);
    endfunction

    function automatic logic is_exact_direct_b(input uop_t uop);
        logic [31:0] direct_target;
        begin
            direct_target = uop.pc + uop.imm;
            is_exact_direct_b = uop.valid && !uop.illegal &&
                (uop.kind == OP_JUMP) && (uop.br == BR_ALWAYS) &&
                !uop.rd_we && uop.predicted_taken &&
                (uop.predicted_target == direct_target);
        end
    endfunction

    function automatic logic is_simple_alu(input uop_t uop);
        is_simple_alu = (uop.kind == OP_ALU);
    endfunction

    function automatic logic uses_alu_queue(input uop_t uop);
        uses_alu_queue = !uop.illegal && (uop.kind == OP_ALU);
    endfunction

    function automatic logic uses_load_queue(input uop_t uop);
        uses_load_queue = !uop.illegal && (uop.kind == OP_LOAD);
    endfunction

    function automatic logic uses_special_queue(input uop_t uop);
        uses_special_queue = !uop.illegal &&
            ((uop.kind == OP_MUL) || is_control(uop));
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

    function automatic logic [31:0] translate_data_address(input logic [31:0] address);
        begin
            translate_data_address = translate_virtual_address(
                address,
                crmd,
                dmw0,
                dmw1
            );
        end
    endfunction

    function automatic source_t apply_wakeup(input source_t source);
        source_t value;
        begin
            value = source;
            if (!source.ready) begin
                if (exec0_wb_valid && (exec0_id_q == source.tag)) begin
                    value.ready = 1'b1;
                    value.data = exec0_result;
                end else if (exec1_wb_valid &&
                             (exec1_id_q == source.tag)) begin
                    value.ready = 1'b1;
                    value.data = exec1_result;
                end else if (mem_wb_valid &&
                             (mem_wb_tag == source.tag)) begin
                    value.ready = 1'b1;
                    value.data = mem_wb_data;
                end else if (mul_wake_valid &&
                             (mul_out_tag == source.tag)) begin
                    value.ready = 1'b1;
                    value.data = mul_out_data;
                end
            end
            apply_wakeup = value;
        end
    endfunction

    function automatic source_t apply_mul_preview(input source_t source);
        source_t value;
        begin
            value = source;
            if (!value.ready && mul_preview_fresh &&
                (mul_preview_wake_tag == source.tag)) begin
                value.ready = 1'b1;
                value.data = mul_preview_data;
            end
            apply_mul_preview = value;
        end
    endfunction

    function automatic source_t refresh_alu_ingress(input source_t source);
        source_t value;
        begin
            value = apply_wakeup(source);
            value = apply_mul_preview(value);
            refresh_alu_ingress = value;
        end
    endfunction

    function automatic source_t resolve_source(
        input logic use_source,
        input logic [4:0] reg_index
    );
        source_t value;
        rob_tag_t producer;
        rob_index_t producer_index;
        begin
            value.ready = 1'b1;
            value.tag = '0;
            value.data = 32'b0;
            producer = '0;
            producer_index = '0;
            if (use_source && (reg_index != 5'd0)) begin
                if (rat_valid_q[reg_index]) begin
                    producer = rat_tag_q[reg_index];
                    producer_index = producer[ROB_INDEX_WIDTH-1:0];
                    value.ready = 1'b0;
                    value.tag = producer;
                    value = apply_wakeup(value);
                    if (!value.ready && rob_q[producer_index].valid &&
                        (rob_q[producer_index].id == producer) &&
                        rob_q[producer_index].done) begin
                        value.ready = 1'b1;
                        value.data = rob_q[producer_index].result;
                    end
                end else begin
                    value.data = regs_q[reg_index];
                end
            end
            resolve_source = value;
        end
    endfunction

    // Conservative source resolution for the allocation-pair fast path.
    // Unlike resolve_source, this does not compare against current-cycle
    // completion buses.  A producer already marked done in the ROB is safe;
    // a producer waking on this edge is left for the issue queues.
    function automatic source_t resolve_source_steady(
        input logic use_source,
        input logic [4:0] reg_index
    );
        source_t value;
        rob_tag_t producer;
        rob_index_t producer_index;
        begin
            value.ready = 1'b1;
            value.tag = '0;
            value.data = 32'b0;
            producer = '0;
            producer_index = '0;
            if (use_source && (reg_index != 5'd0)) begin
                if (rat_valid_q[reg_index]) begin
                    producer = rat_tag_q[reg_index];
                    producer_index = producer[ROB_INDEX_WIDTH-1:0];
                    value.ready = 1'b0;
                    value.tag = producer;
                    if (rob_q[producer_index].valid &&
                        (rob_q[producer_index].id == producer) &&
                        rob_q[producer_index].done) begin
                        value.ready = 1'b1;
                        value.data = rob_q[producer_index].result;
                    end
                end else begin
                    value.data = regs_q[reg_index];
                end
            end
            resolve_source_steady = value;
        end
    endfunction

    dual_instruction_frontend #(
        .FIFO_DEPTH(8),
        .CACHE_INDEX_BITS(ICACHE_INDEX_BITS),
        .RESET_PC(RESET_PC)
    ) u_frontend (
        .clk(clk),
        .rstn(rstn),
        .flush_valid_i(frontend_flush),
        .flush_pc_i(frontend_flush_pc),
        .invalidate_valid_i(icache_invalidate),
        .invalidate_all_i(icache_invalidate_all),
        .invalidate_index_i(icache_invalidate_index),
        .invalidate_addr_i(icache_invalidate_addr),
        .lookup_addr_o(frontend_lookup_addr),
        .lookup_cacheable_i(inst_lookup_attr.cacheable),
        .predictor_update_valid_i(predictor_update_valid),
        .predictor_update_pc_i(predictor_update_pc),
        .predictor_update_history_i(predictor_update_history),
        .predictor_update_taken_i(predictor_update_taken),
        .predictor_update_target_i(predictor_update_target),
        .imem_req_valid_o(frontend_imem_req_valid),
        .imem_req_ready_i(frontend_imem_req_ready),
        .imem_req_addr_o(frontend_imem_req_addr),
        .imem_rsp_valid_i(inst_rsp_valid_i),
        .imem_rsp_data_i(inst_rsp_data_i),
        .slot0_o(fetch0),
        .slot1_o(fetch1),
        .consume_i(frontend_consume)
    );

    address_attributes u_inst_lookup_attributes (
        .virtual_i(frontend_lookup_addr),
        .instruction_i(1'b1),
        .crmd_i(crmd),
        .dmw0_i(dmw0),
        .dmw1_i(dmw1),
        .attr_o(inst_lookup_attr)
    );

    address_attributes u_inst_attributes (
        .virtual_i(frontend_imem_req_addr),
        .instruction_i(1'b1),
        .crmd_i(crmd),
        .dmw0_i(dmw0),
        .dmw1_i(dmw1),
        .attr_o(inst_addr_attr)
    );

    assign inst_req_valid_o = frontend_imem_req_valid;
    assign frontend_imem_req_ready = inst_req_ready_i;
    assign inst_req_addr_o = inst_addr_attr.physical;

    la32_decoder u_decoder0 (
        .valid_i(fetch0.valid),
        .pc_i(fetch0.pc),
        .inst_i(fetch0.inst),
        .predicted_taken_i(fetch0.predicted_taken),
        .predicted_target_i(fetch0.predicted_target),
        .predicted_history_i(fetch0.predicted_history),
        .uop_o(frontend_decode0)
    );

    la32_decoder u_decoder1 (
        .valid_i(fetch1.valid),
        .pc_i(fetch1.pc),
        .inst_i(fetch1.inst),
        .predicted_taken_i(fetch1.predicted_taken),
        .predicted_target_i(fetch1.predicted_target),
        .predicted_history_i(fetch1.predicted_history),
        .uop_o(frontend_decode1)
    );

    // The exact-target proof is registered with the decoded instruction so
    // allocation sees a one-bit certificate rather than a PC adder/compare.
    assign frontend_decode0_direct_b_exact =
        is_exact_direct_b(frontend_decode0);

    dual_decode_buffer u_decode_buffer (
        .clk(clk),
        .rstn(rstn),
        .flush_i(frontend_flush),
        .input0_i(frontend_decode0),
        .input1_i(frontend_decode1),
        .input0_direct_b_exact_i(frontend_decode0_direct_b_exact),
        .input_consume_o(frontend_consume),
        .output0_o(decode0),
        .output1_o(decode1),
        .output0_direct_b_exact_o(decode0_direct_b_exact),
        .output_pair_direct_target_o(decode_pair_direct_target),
        .output0_use_rj_o(decode0_use_rj),
        .output0_rj_o(decode0_rj),
        .output0_use_rk_o(decode0_use_rk),
        .output0_rk_o(decode0_rk),
        .output1_use_rj_o(decode1_use_rj),
        .output1_rj_o(decode1_rj),
        .output1_use_rk_o(decode1_use_rk),
        .output1_rk_o(decode1_rk),
        .output_release_i(alloc_count)
    );

    compact_issue_queue #(
        .DEPTH(ALU_QUEUE_DEPTH),
        .TAG_WIDTH(ROB_TAG_WIDTH),
        .ROB_INDEX_WIDTH(ROB_INDEX_WIDTH),
        .BYPASS_EXEC0_WAKE(1'b0),
        .BYPASS_MEMORY_WAKE(1'b0),
        .ENABLE_DEPENDENCY_FOLLOW(1'b1),
        .USE_AGE_MATRIX(1'b1)
    ) u_alu_queue0 (
        .clk(clk),
        .rstn(rstn),
        .retire_count_i(retire_count),
        .flush_valid_i(branch_mispredict),
        .flush_age_i(branch_age),
        .dispatch0_valid_i(alu0_dispatch_to_queue),
        .dispatch0_tag_i(alu0_dispatch_q.tag),
        .dispatch0_age_i(alu0_dispatch_queue_age),
        .dispatch0_uop_i(alu0_dispatch_q.uop),
        .dispatch0_src1_ready_i(alu0_dispatch_src1_now.ready),
        .dispatch0_src1_tag_i(alu0_dispatch_src1_now.tag),
        .dispatch0_src1_data_i(alu0_dispatch_src1_now.data),
        .dispatch0_src2_ready_i(alu0_dispatch_src2_now.ready),
        .dispatch0_src2_tag_i(alu0_dispatch_src2_now.tag),
        .dispatch0_src2_data_i(alu0_dispatch_src2_now.data),
        .dispatch1_valid_i(1'b0),
        .dispatch1_tag_i('0),
        .dispatch1_age_i('0),
        .dispatch1_uop_i('0),
        .dispatch1_src1_ready_i(1'b1),
        .dispatch1_src1_tag_i('0),
        .dispatch1_src1_data_i(32'b0),
        .dispatch1_src2_ready_i(1'b1),
        .dispatch1_src2_tag_i('0),
        .dispatch1_src2_data_i(32'b0),
        .dispatch_capacity_o(alu0_queue_capacity),
        .empty_o(alu0_queue_empty),
        .wake0_valid_i(exec0_alu0_wake_valid_q),
        .wake0_tag_i(exec0_id_q),
        .wake0_data_i(exec0_result),
        .wake1_valid_i(exec1_wb_valid),
        .wake1_tag_i(exec1_id_q),
        .wake1_data_i(exec1_result),
        .wake2_valid_i(mem_wb_valid),
        .wake2_tag_i(mem_wb_tag),
        .wake2_data_i(mem_wb_data),
        .wake3_valid_i(mul_preview_fresh),
        .wake3_tag_i(mul_preview_wake_tag),
        .wake3_data_i(mul_preview_data),
        .address_hint_valid_i(1'b0),
        .address_hint_tag_i('0),
        .issue_valid_o(alu0_candidate_valid),
        .issue_ready_i(alu0_issue_ready),
        .issue_tag_o(alu0_candidate_tag),
        .issue_uop_o(alu0_candidate_uop),
        .issue_src1_o(alu0_candidate_src1),
        .issue_src2_o(alu0_candidate_src2),
        .issue_effective_addr_o(),
        .issue_age_o(alu0_candidate_age),
        .issue_writes_o(alu0_candidate_writes),
        .issue_short_writes_o(alu0_candidate_short_writes),
        .issue_wake1_dependency_o(alu0_candidate_wake1_dependency),
        .waiting_valid_o(),
        .waiting_ready_i(1'b0),
        .waiting_tag_o(),
        .waiting_uop_o(),
        .waiting_src1_tag_o(),
        .waiting_age_o(),
        .wake1_zero_word_load_o(),
        .address_hint_zero_word_load_o(),
        .reserve_search_valid_i(follow_search_valid),
        .reserve_search_tag_i(follow_search_tag),
        .follow_wake0_valid_i(mem_wb_valid),
        .follow_wake0_tag_i(mem_wb_tag),
        .follow_wake0_data_i(mem_wb_data),
        .follow_wake1_valid_i(mul_early_fresh),
        .follow_wake1_tag_i(mul_early_tag),
        .follow_wake1_data_i(mul_early_data),
        .follow_valid_o(alu0_follow_valid),
        .follow_ready_i(alu0_follow_ready),
        .follow_tag_o(alu0_follow_tag),
        .follow_age_o(alu0_follow_age),
        .follow_uop_o(alu0_follow_uop),
        .follow_src1_o(alu0_follow_src1),
        .follow_src2_o(alu0_follow_src2)
    );

    compact_issue_queue #(
        .DEPTH(ALU_QUEUE_DEPTH),
        .TAG_WIDTH(ROB_TAG_WIDTH),
        .ROB_INDEX_WIDTH(ROB_INDEX_WIDTH),
        .BYPASS_EXEC0_WAKE(1'b0),
        .BYPASS_MEMORY_WAKE(1'b0),
        .ENABLE_DEPENDENCY_FOLLOW(1'b1),
        .USE_AGE_MATRIX(1'b1)
    ) u_alu_queue1 (
        .clk(clk),
        .rstn(rstn),
        .retire_count_i(retire_count),
        .flush_valid_i(branch_mispredict),
        .flush_age_i(branch_age),
        .dispatch0_valid_i(alu1_dispatch_to_queue),
        .dispatch0_tag_i(alu1_dispatch_q.tag),
        .dispatch0_age_i(alu1_dispatch_queue_age),
        .dispatch0_uop_i(alu1_dispatch_q.uop),
        .dispatch0_src1_ready_i(alu1_dispatch_src1_now.ready),
        .dispatch0_src1_tag_i(alu1_dispatch_src1_now.tag),
        .dispatch0_src1_data_i(alu1_dispatch_src1_now.data),
        .dispatch0_src2_ready_i(alu1_dispatch_src2_now.ready),
        .dispatch0_src2_tag_i(alu1_dispatch_src2_now.tag),
        .dispatch0_src2_data_i(alu1_dispatch_src2_now.data),
        .dispatch1_valid_i(1'b0),
        .dispatch1_tag_i('0),
        .dispatch1_age_i('0),
        .dispatch1_uop_i('0),
        .dispatch1_src1_ready_i(1'b1),
        .dispatch1_src1_tag_i('0),
        .dispatch1_src1_data_i(32'b0),
        .dispatch1_src2_ready_i(1'b1),
        .dispatch1_src2_tag_i('0),
        .dispatch1_src2_data_i(32'b0),
        .dispatch_capacity_o(alu1_queue_capacity),
        .empty_o(alu1_queue_empty),
        .wake0_valid_i(exec0_alu1_wake_valid_q),
        .wake0_tag_i(exec0_id_q),
        .wake0_data_i(exec0_result),
        .wake1_valid_i(exec1_wb_valid),
        .wake1_tag_i(exec1_id_q),
        .wake1_data_i(exec1_result),
        .wake2_valid_i(mem_wb_valid),
        .wake2_tag_i(mem_wb_tag),
        .wake2_data_i(mem_wb_data),
        .wake3_valid_i(mul_preview_fresh),
        .wake3_tag_i(mul_preview_wake_tag),
        .wake3_data_i(mul_preview_data),
        .address_hint_valid_i(1'b0),
        .address_hint_tag_i('0),
        .issue_valid_o(alu1_candidate_valid),
        .issue_ready_i(alu1_issue_ready),
        .issue_tag_o(alu1_candidate_tag),
        .issue_uop_o(alu1_candidate_uop),
        .issue_src1_o(alu1_candidate_src1),
        .issue_src2_o(alu1_candidate_src2),
        .issue_effective_addr_o(),
        .issue_age_o(alu1_candidate_age),
        .issue_writes_o(alu1_candidate_writes),
        .issue_short_writes_o(alu1_candidate_short_writes),
        .issue_wake1_dependency_o(alu1_candidate_wake1_dependency),
        .waiting_valid_o(),
        .waiting_ready_i(1'b0),
        .waiting_tag_o(),
        .waiting_uop_o(),
        .waiting_src1_tag_o(),
        .waiting_age_o(),
        .wake1_zero_word_load_o(),
        .address_hint_zero_word_load_o(),
        .reserve_search_valid_i(follow_search_valid),
        .reserve_search_tag_i(follow_search_tag),
        .follow_wake0_valid_i(mem_wb_valid),
        .follow_wake0_tag_i(mem_wb_tag),
        .follow_wake0_data_i(mem_wb_data),
        .follow_wake1_valid_i(mul_early_fresh),
        .follow_wake1_tag_i(mul_early_tag),
        .follow_wake1_data_i(mul_early_data),
        .follow_valid_o(alu1_follow_valid),
        .follow_ready_i(alu1_follow_ready),
        .follow_tag_o(alu1_follow_tag),
        .follow_age_o(alu1_follow_age),
        .follow_uop_o(alu1_follow_uop),
        .follow_src1_o(alu1_follow_src1),
        .follow_src2_o(alu1_follow_src2)
    );

    compact_issue_queue #(
        .DEPTH(LOAD_QUEUE_DEPTH),
        .TAG_WIDTH(ROB_TAG_WIDTH),
        .ROB_INDEX_WIDTH(ROB_INDEX_WIDTH),
        .BYPASS_EXEC0_WAKE(1'b0),
        .BYPASS_EXEC1_WAKE(1'b0),
        .BYPASS_MEMORY_WAKE(1'b0),
        .BYPASS_MUL_WAKE(1'b0),
        .ENABLE_WAKE1_LOAD_HINT(1'b1),
        .PRECOMPUTE_EFFECTIVE_ADDR(1'b1),
        .USE_AGE_MATRIX(1'b1),
        .DUAL_DISPATCH_AGE_MATRIX(1'b1),
        .ORDER_BY_AGE(1'b1),
        .STRICT_AGE_ORDER(1'b1)
    ) u_load_queue (
        .clk(clk),
        .rstn(rstn),
        .retire_count_i(retire_count),
        .flush_valid_i(branch_mispredict),
        .flush_age_i(branch_age),
        .dispatch0_valid_i(alloc0_fire && alloc0_is_load),
        .dispatch0_tag_i(alloc0_id),
        .dispatch0_age_i(alloc0_age),
        .dispatch0_uop_i(decode0),
        .dispatch0_src1_ready_i(alloc0_src1.ready),
        .dispatch0_src1_tag_i(alloc0_src1.tag),
        .dispatch0_src1_data_i(alloc0_src1.data),
        .dispatch0_src2_ready_i(alloc0_src2.ready),
        .dispatch0_src2_tag_i(alloc0_src2.tag),
        .dispatch0_src2_data_i(alloc0_src2.data),
        .dispatch1_valid_i(alloc1_fire && alloc1_is_load),
        .dispatch1_tag_i(alloc1_id),
        .dispatch1_age_i(alloc1_age),
        .dispatch1_uop_i(decode1),
        .dispatch1_src1_ready_i(alloc1_src1.ready),
        .dispatch1_src1_tag_i(alloc1_src1.tag),
        .dispatch1_src1_data_i(alloc1_src1.data),
        .dispatch1_src2_ready_i(alloc1_src2.ready),
        .dispatch1_src2_tag_i(alloc1_src2.tag),
        .dispatch1_src2_data_i(alloc1_src2.data),
        .dispatch_capacity_o(load_dispatch_capacity),
        .empty_o(load_queue_empty),
        .wake0_valid_i(exec0_wb_valid),
        .wake0_tag_i(exec0_id_q),
        .wake0_data_i(exec0_result),
        .wake1_valid_i(exec1_wb_valid),
        .wake1_tag_i(exec1_id_q),
        .wake1_data_i(exec1_result),
        .wake2_valid_i(mem_wb_valid),
        .wake2_tag_i(mem_wb_tag),
        .wake2_data_i(mem_wb_data),
        .wake3_valid_i(mul_wake_valid),
        .wake3_tag_i(mul_out_tag),
        .wake3_data_i(mul_out_data),
        .address_hint_valid_i(chain_preview_fresh),
        .address_hint_tag_i(chain_preview_tag_q),
        .issue_valid_o(load_candidate_valid),
        .issue_ready_i(load_issue_ready),
        .issue_tag_o(load_candidate_tag),
        .issue_uop_o(load_candidate_uop),
        .issue_src1_o(load_candidate_src1),
        .issue_src2_o(load_candidate_src2),
        .issue_effective_addr_o(load_candidate_effective_addr),
        .issue_age_o(load_candidate_age),
        .issue_writes_o(load_candidate_writes),
        .issue_short_writes_o(load_candidate_short_writes),
        .issue_wake1_dependency_o(),
        .waiting_valid_o(load_wait_valid),
        .waiting_ready_i(load_wait_ready),
        .waiting_tag_o(load_wait_tag),
        .waiting_uop_o(load_wait_uop),
        .waiting_src1_tag_o(load_wait_src1_tag),
        .waiting_age_o(load_wait_age),
        .wake1_zero_word_load_o(load_early_word_wake1),
        .address_hint_zero_word_load_o(load_early_word_chain),
        .reserve_search_valid_i(1'b0),
        .reserve_search_tag_i('0),
        .follow_wake0_valid_i(1'b0),
        .follow_wake0_tag_i('0),
        .follow_wake0_data_i(32'b0),
        .follow_wake1_valid_i(1'b0),
        .follow_wake1_tag_i('0),
        .follow_wake1_data_i(32'b0),
        .follow_valid_o(),
        .follow_ready_i(1'b0),
        .follow_tag_o(),
        .follow_age_o(),
        .follow_uop_o(),
        .follow_src1_o(),
        .follow_src2_o()
    );

    compact_issue_queue #(
        .DEPTH(SPECIAL_QUEUE_DEPTH),
        .TAG_WIDTH(ROB_TAG_WIDTH),
        .ROB_INDEX_WIDTH(ROB_INDEX_WIDTH),
        .ORDER_BY_AGE(1'b0)
    ) u_special_queue (
        .clk(clk),
        .rstn(rstn),
        .retire_count_i(retire_count),
        .flush_valid_i(branch_mispredict),
        .flush_age_i(branch_age),
        .dispatch0_valid_i(alloc0_fire && alloc0_is_special),
        .dispatch0_tag_i(alloc0_id),
        .dispatch0_age_i(alloc0_age),
        .dispatch0_uop_i(decode0),
        .dispatch0_src1_ready_i(alloc0_src1.ready),
        .dispatch0_src1_tag_i(alloc0_src1.tag),
        .dispatch0_src1_data_i(alloc0_src1.data),
        .dispatch0_src2_ready_i(alloc0_src2.ready),
        .dispatch0_src2_tag_i(alloc0_src2.tag),
        .dispatch0_src2_data_i(alloc0_src2.data),
        .dispatch1_valid_i(alloc1_fire && alloc1_is_special &&
                           !alu_control_direct_issue),
        .dispatch1_tag_i(alloc1_id),
        .dispatch1_age_i(alloc1_age),
        .dispatch1_uop_i(decode1),
        .dispatch1_src1_ready_i(alloc1_src1.ready),
        .dispatch1_src1_tag_i(alloc1_src1.tag),
        .dispatch1_src1_data_i(alloc1_src1.data),
        .dispatch1_src2_ready_i(alloc1_src2.ready),
        .dispatch1_src2_tag_i(alloc1_src2.tag),
        .dispatch1_src2_data_i(alloc1_src2.data),
        .dispatch_capacity_o(special_dispatch_capacity),
        .empty_o(special_queue_empty),
        .wake0_valid_i(exec0_wb_valid),
        .wake0_tag_i(exec0_id_q),
        .wake0_data_i(exec0_result),
        .wake1_valid_i(exec1_wb_valid),
        .wake1_tag_i(exec1_id_q),
        .wake1_data_i(exec1_result),
        .wake2_valid_i(mem_wb_valid),
        .wake2_tag_i(mem_wb_tag),
        .wake2_data_i(mem_wb_data),
        .wake3_valid_i(mul_wake_valid),
        .wake3_tag_i(mul_out_tag),
        .wake3_data_i(mul_out_data),
        .address_hint_valid_i(1'b0),
        .address_hint_tag_i('0),
        .issue_valid_o(special_candidate_valid),
        .issue_ready_i(special_issue_ready),
        .issue_tag_o(special_candidate_tag),
        .issue_uop_o(special_candidate_uop),
        .issue_src1_o(special_candidate_src1),
        .issue_src2_o(special_candidate_src2),
        .issue_effective_addr_o(),
        .issue_age_o(special_candidate_age),
        .issue_writes_o(special_candidate_writes),
        .issue_short_writes_o(special_candidate_short_writes),
        .issue_wake1_dependency_o(),
        .waiting_valid_o(),
        .waiting_ready_i(1'b0),
        .waiting_tag_o(),
        .waiting_uop_o(),
        .waiting_src1_tag_o(),
        .waiting_age_o(),
        .wake1_zero_word_load_o(),
        .address_hint_zero_word_load_o(),
        .reserve_search_valid_i(1'b0),
        .reserve_search_tag_i('0),
        .follow_wake0_valid_i(1'b0),
        .follow_wake0_tag_i('0),
        .follow_wake0_data_i(32'b0),
        .follow_wake1_valid_i(1'b0),
        .follow_wake1_tag_i('0),
        .follow_wake1_data_i(32'b0),
        .follow_valid_o(),
        .follow_ready_i(1'b0),
        .follow_tag_o(),
        .follow_age_o(),
        .follow_uop_o(),
        .follow_src1_o(),
        .follow_src2_o()
    );

    store_order_queue #(
        .DEPTH(STORE_ORDER_DEPTH),
        .TAG_WIDTH(ROB_TAG_WIDTH),
        .ROB_INDEX_WIDTH(ROB_INDEX_WIDTH)
    ) u_store_order_queue (
        .clk(clk),
        .rstn(rstn),
        .retire_count_i(retire_count),
        .flush_valid_i(branch_mispredict),
        .flush_age_i(branch_age),
        .alloc0_valid_i(alloc0_fire && alloc0_is_store),
        .alloc0_tag_i(alloc0_id),
        .alloc0_age_i(alloc0_age),
        .alloc0_mem_i(decode0.mem),
        .alloc0_base_ready_i(alloc0_src1.ready),
        .alloc0_base_tag_i(alloc0_src1.tag),
        .alloc0_base_data_i(alloc0_src1.data),
        .alloc0_value_ready_i(alloc0_src2.ready),
        .alloc0_value_tag_i(alloc0_src2.tag),
        .alloc0_value_data_i(alloc0_src2.data),
        .alloc0_imm_i(decode0.imm),
        .alloc1_valid_i(alloc1_fire && alloc1_is_store),
        .alloc1_tag_i(alloc1_id),
        .alloc1_age_i(alloc1_age),
        .alloc1_mem_i(decode1.mem),
        .alloc1_base_ready_i(alloc1_src1.ready),
        .alloc1_base_tag_i(alloc1_src1.tag),
        .alloc1_base_data_i(alloc1_src1.data),
        .alloc1_value_ready_i(alloc1_src2.ready),
        .alloc1_value_tag_i(alloc1_src2.tag),
        .alloc1_value_data_i(alloc1_src2.data),
        .alloc1_imm_i(decode1.imm),
        .alloc_capacity_o(store_order_capacity),
        .retire_query_valid_i(store_retire_query_valid),
        .retire_query_tag_i(store_retire_query_tag),
        .retire_ready_o(store_retire_ready),
        .retire_addr_o(store_retire_addr),
        .retire_target_o(store_retire_target),
        .retire_cacheable_o(store_retire_cacheable),
        .retire_be_o(store_retire_be),
        .retire_data_o(store_retire_data),
        .retire_valid_i(store_order_retire_valid),
        .retire_tag_i(store_order_retire_tag),
        .wake0_valid_i(exec0_wb_valid),
        .wake0_tag_i(exec0_id_q),
        .wake0_data_i(exec0_result),
        .wake1_valid_i(exec1_wb_valid),
        .wake1_tag_i(exec1_id_q),
        .wake1_data_i(exec1_result),
        .wake2_valid_i(mem_wb_valid),
        .wake2_tag_i(mem_wb_tag),
        .wake2_data_i(mem_wb_data),
        .wake3_valid_i(mul_wake_valid),
        .wake3_tag_i(mul_out_tag),
        .wake3_data_i(mul_out_data),
        .crmd_i(crmd),
        .dmw0_i(dmw0),
        .dmw1_i(dmw1),
        .query_valid_i(store_order_query_retry || load_prep_valid_q),
        .query_age_i(store_order_query_age),
        .query_addr_i(store_order_query_addr),
        .query_ready_o(store_order_query_ready),
        .query1_valid_i(1'b1),
        .query1_age_i(load_wait_age),
        .query1_addr_i(chain_preview_memory_addr),
        .query1_ready_o(store_order_query_chain_ready),
        .query2_valid_i(1'b1),
        .query2_age_i(load_wait_age),
        .query2_addr_i(load_fast1_zero_memory_addr),
        .query2_ready_o(store_order_query_exec1_ready),
        .empty_o(store_order_empty)
    );

    load_address_chain_tracker #(
        .TAG_WIDTH(ROB_TAG_WIDTH),
        .ROB_INDEX_WIDTH(ROB_INDEX_WIDTH)
    ) u_load_address_chain_tracker (
        .clk(clk),
        .rstn(rstn),
        .retire_count_i(retire_count),
        .flush_valid_i(branch_mispredict),
        .flush_age_i(branch_age),
        .capture0_valid_i(alu0_dispatch_to_queue &&
                          (chain_capture0_and ||
                           chain_capture0_shift2 || chain_capture0_add)),
        .capture0_and_i(chain_capture0_and),
        .capture0_shift2_i(chain_capture0_shift2),
        .capture0_add_i(chain_capture0_add),
        .capture0_tag_i(alu0_dispatch_q.tag),
        .capture0_age_i(alu0_dispatch_queue_age),
        .capture0_dependency_i(chain_capture0_shift2
            ? alu0_dispatch_q.src1.tag
            : chain_capture0_dependency),
        .capture0_base_i(chain_capture0_base),
        .capture1_valid_i(alu1_dispatch_to_queue &&
                          (chain_capture1_and ||
                           chain_capture1_shift2 || chain_capture1_add)),
        .capture1_and_i(chain_capture1_and),
        .capture1_shift2_i(chain_capture1_shift2),
        .capture1_add_i(chain_capture1_add),
        .capture1_tag_i(alu1_dispatch_q.tag),
        .capture1_age_i(alu1_dispatch_queue_age),
        .capture1_dependency_i(chain_capture1_shift2
            ? alu1_dispatch_q.src1.tag
            : chain_capture1_dependency),
        .capture1_base_i(chain_capture1_base),
        .launch0_valid_i(chain_source0_valid),
        .launch0_tag_i(chain_source0_tag),
        .launch0_xor_i(chain_source0_xor),
        .launch1_valid_i(chain_source1_valid),
        .launch1_tag_i(chain_source1_tag),
        .launch1_xor_i(chain_source1_xor),
        .preview_valid_o(chain_preview_launch_valid),
        .preview_tag_o(chain_preview_launch_tag),
        .preview_addr_o(chain_preview_launch_addr)
    );

    alu_unit u_alu0 (
        .alu_i(exec0_uop_q.alu),
        .lhs_i(exec0_alu_lhs_q),
        .rhs_i(exec0_alu_rhs_q),
        .result_o(exec0_alu_result)
    );

    alu_unit u_alu1 (
        .alu_i(exec1_uop_q.alu),
        .lhs_i(exec1_alu_lhs_q),
        .rhs_i(exec1_alu_rhs_q),
        .result_o(exec1_alu_result)
    );

    mul_pipe #(
        .LATENCY(MUL_PIPE_LATENCY),
        .TAG_WIDTH(ROB_TAG_WIDTH)
    ) u_multiplier (
        .clk(clk),
        .rstn(rstn),
        .valid_i(mul_issue_fire),
        .rd_i(special_candidate_tag),
        .lhs_i(special_candidate_src1),
        .rhs_i(special_candidate_src2),
        .ready_o(mul_ready),
        .early_valid_o(mul_early_valid),
        .early_rd_o(mul_early_tag),
        .early_result_o(mul_early_data),
        .preview_valid_o(mul_preview_valid),
        .preview_rd_o(mul_preview_tag),
        .preview_result_o(mul_preview_data),
        .valid_o(mul_out_valid),
        .rd_o(mul_out_tag),
        .result_o(mul_out_data)
    );

    assign mul_issue_fire = !branch_mispredict &&
        !branch_mispredict_now && mul_candidate_eligible;

    write_through_word_cache #(
        .INDEX_BITS(DCACHE_INDEX_BITS)
    ) u_dcache (
        .clk(clk),
        .rstn(rstn),
        .lookup_valid_i(load_prep_fill || dcache_lookup_fast_start),
        .lookup_cacheable_i(dcache_lookup_fast_start
            ? (load_exec_candidate_cacheable &&
               (load_exec_candidate_uop.mem == MEM_LD_W))
            : (load_candidate_cacheable &&
               (load_candidate_uop.mem == MEM_LD_W))),
        .lookup_addr_i(dcache_lookup_fast_start
            ? load_exec_candidate_memory_addr
            : load_candidate_memory_addr),
        .lookup_valid_o(dcache_lookup_valid),
        .lookup_ready_i(dcache_lookup_release),
        .lookup_hit_o(dcache_lookup_hit),
        .lookup_data_o(dcache_lookup_data),
        .ready_o(dcache_ready),
        .fill_valid_i(mem_completion_fresh && mem_guard_fill_q),
        .fill_addr_i(mem_guard_addr_q),
        .fill_data_i(mem_load_done_data),
        .fill_drop_o(),
        .store_valid_i(mem_store_valid && mem_store_ready),
        .store_cacheable_i(mem_store_cacheable),
        .store_addr_i(mem_store_addr),
        .store_be_i(mem_store_be),
        .store_data_i(mem_store_data),
        .invalidate_valid_i(dcache_invalidate),
        .invalidate_all_i(dcache_invalidate_all),
        .invalidate_addr_i(dcache_invalidate_addr)
    );

    ooo_memory_lane #(
        .TAG_WIDTH(ROB_TAG_WIDTH),
        .STORE_BUFFER_DEPTH(STORE_BUFFER_DEPTH)
    ) u_memory_lane (
        .clk(clk),
        .rstn(rstn),
        .load_valid_i(mem_load_launch),
        .load_ready_o(mem_load_ready),
        .load_tag_i(exec0_id_q),
        .load_op_i(exec0_uop_q.mem),
        .load_addr_i(exec0_memory_addr),
        .load_target_i(exec0_memory_target_q),
        .load_done_o(mem_load_done),
        .load_done_tag_o(),
        .load_done_data_o(mem_load_done_data),
        .store_valid_i(mem_store_valid),
        .store_ready_o(mem_store_ready),
        .store_addr_i(mem_store_addr),
        .store_target_i(mem_store_target),
        .store_be_i(mem_store_be),
        .store_data_i(mem_store_data),
        .store_empty_o(mem_store_lane_empty),
        .data_req_valid_o(data_req_valid_o),
        .data_req_ready_i(data_req_ready_i),
        .data_req_write_o(data_req_write_o),
        .data_req_be_o(data_req_be_o),
        .data_req_addr_o(data_req_addr_o),
        .data_req_target_o(data_req_target_o),
        .data_req_wdata_o(data_req_wdata_o),
        .data_req_tag_o(data_req_tag_o),
        .data_rsp_valid_i(data_rsp_valid_i),
        .data_rsp_rdata_i(data_rsp_rdata_i)
    );

    system_control #(
        .RESET_CRMD(RESET_CRMD),
        .ICACHE_INDEX_BITS(ICACHE_INDEX_BITS),
        .DCACHE_INDEX_BITS(DCACHE_INDEX_BITS)
    ) u_system_control (
        .clk(clk),
        .rstn(rstn),
        .valid_i(system_valid),
        .op_i(head0_entry.uop.sys),
        .csr_addr_i(head0_entry.uop.csr_addr),
        .src1_i(system_src1_q),
        .src2_i(system_src2_q),
        .effective_addr_i(system_src1_q + head0_entry.uop.imm),
        .cacop_code_i(head0_entry.uop.cacop_code),
        .ready_o(system_ready),
        .result_o(system_result),
        .state_change_o(system_state_change),
        .icache_invalidate_o(system_icache_invalidate),
        .icache_invalidate_all_o(system_icache_invalidate_all),
        .icache_invalidate_index_o(system_icache_invalidate_index),
        .icache_invalidate_addr_o(system_icache_invalidate_addr),
        .dcache_invalidate_o(system_dcache_invalidate),
        .dcache_invalidate_all_o(system_dcache_invalidate_all),
        .dcache_invalidate_index_o(),
        .dcache_invalidate_addr_o(system_dcache_invalidate_addr),
        .crmd_o(crmd),
        .dmw0_o(dmw0),
        .dmw1_o(dmw1)
    );

    assign icache_invalidate = system_icache_invalidate;
    assign icache_invalidate_all = system_icache_invalidate_all ||
                                   system_state_change;
    assign icache_invalidate_index = system_icache_invalidate_index;
    assign icache_invalidate_addr = system_icache_invalidate_addr;
    assign dcache_invalidate = system_dcache_invalidate;
    assign dcache_invalidate_all = system_dcache_invalidate_all ||
                                   system_state_change;
    assign dcache_invalidate_addr =
        (system_dcache_invalidate_addr[31:24] == 8'hbf)
            ? system_dcache_invalidate_addr
            : translate_data_address(system_dcache_invalidate_addr);

    assign alloc0_index = tail_q;
    assign alloc1_index = increment_index(tail_q);
    assign alloc0_id = {~slot_epoch_q[alloc0_index], alloc0_index};
    assign alloc1_id = {~slot_epoch_q[alloc1_index], alloc1_index};
    // Ages are relative to the post-retirement head at the allocation edge.
    assign alloc0_age = age_after_retire(count_q, retire_count);
    assign alloc1_age = alloc0_age + 1'b1;
    assign alloc0_is_alu = uses_alu_queue(decode0);
    assign alloc1_is_alu = uses_alu_queue(decode1);
    assign alloc0_is_load = uses_load_queue(decode0);
    assign alloc1_is_load = uses_load_queue(decode1);
    assign decode0_direct_b_safe = decode0_direct_b_exact &&
        (!decode1.valid || decode_pair_direct_target);
    assign alloc0_is_special = uses_special_queue(decode0) &&
        !decode0_direct_b_safe;
    assign alloc1_is_special = uses_special_queue(decode1);
    assign alloc0_is_store = !decode0.illegal &&
                             (decode0.kind == OP_STORE);
    assign alloc1_is_store = !decode1.illegal &&
                             (decode1.kind == OP_STORE);
    assign alloc0_alu_bank = alloc0_index[0];
    assign alloc1_alu_bank = alloc1_index[0];

    always_comb begin
        slot0_resource_ready = 1'b1;
        if (alloc0_is_alu) begin
            slot0_resource_ready = alloc0_alu_bank
                ? alu1_dispatch_ready
                : alu0_dispatch_ready;
        end else if (alloc0_is_load) begin
            slot0_resource_ready = (load_dispatch_capacity != 0);
        end else if (alloc0_is_special) begin
            slot0_resource_ready = (special_dispatch_capacity != 0);
        end else if (alloc0_is_store) begin
            slot0_resource_ready = (store_order_capacity != 0);
        end

        pair_load_count = {1'b0, alloc0_is_load} +
                          {1'b0, alloc1_is_load};
        pair_special_count = {1'b0, alloc0_is_special} +
                             {1'b0, alloc1_is_special};
        pair_store_count = {1'b0, alloc0_is_store} +
                           {1'b0, alloc1_is_store};
        pair_resource_ready =
            (pair_load_count <= load_dispatch_capacity) &&
            (pair_special_count <= special_dispatch_capacity) &&
            (pair_store_count <= store_order_capacity);
        if (alloc0_is_alu) begin
            pair_resource_ready = pair_resource_ready &&
                (alloc0_alu_bank
                    ? alu1_dispatch_ready
                    : alu0_dispatch_ready);
        end
        if (alloc1_is_alu) begin
            pair_resource_ready = pair_resource_ready &&
                (alloc1_alu_bank
                    ? alu1_dispatch_ready
                    : alu0_dispatch_ready);
        end
    end

    always_comb begin
        alloc_count = 2'd0;
        if (!branch_mispredict && !serial_pending_q && decode0.valid &&
            (count_q < ROB_DEPTH) && slot0_resource_ready) begin
            if (decode0.serializing) begin
                if ((count_q == 0) && mem_store_empty) begin
                    alloc_count = 2'd1;
                end
            end else if (!(control_pending_q && is_control(decode0))) begin
                alloc_count = 2'd1;
                if (decode1.valid && (count_q <= ROB_DEPTH - 2) &&
                    !decode1.serializing && pair_resource_ready &&
                    (!decode0_direct_b_exact ||
                     decode_pair_direct_target) &&
                    !((control_pending_q ||
                       (is_control(decode0) &&
                        !decode0_direct_b_safe)) &&
                      is_control(decode1))) begin
                    alloc_count = 2'd2;
                end
            end
        end
    end

    assign alloc0_fire = (alloc_count != 0);
    assign alloc1_fire = (alloc_count == 2);
    assign alloc0_direct_b = alloc0_fire && decode0_direct_b_safe;
    assign alloc0_control = alloc0_fire && is_control(decode0) &&
        !decode0_direct_b_safe;
    assign alloc1_control = alloc1_fire && is_control(decode1);
    assign allocate_branch = alloc0_control || alloc1_control;
    assign allocated_branch_id = alloc0_control ? alloc0_id : alloc1_id;

    always_comb begin
        alloc0_src1 = resolve_source(decode0_use_rj, decode0_rj);
        alloc0_src2 = resolve_source(decode0_use_rk, decode0_rk);
        alloc1_src1 = resolve_source(decode1_use_rj, decode1_rj);
        alloc1_src2 = resolve_source(decode1_use_rk, decode1_rk);
        alloc0_pair_src1 = resolve_source_steady(decode0_use_rj, decode0_rj);
        alloc0_pair_src2 = resolve_source_steady(decode0_use_rk, decode0_rk);
        alloc1_pair_src1 = resolve_source_steady(decode1_use_rj, decode1_rj);
        alloc1_pair_src2 = resolve_source_steady(decode1_use_rk, decode1_rk);

        if (alloc0_fire && decode0.rd_we && (decode0.rd != 5'd0)) begin
            if (decode1.use_rj && (decode1.rj == decode0.rd)) begin
                alloc1_src1.ready = 1'b0;
                alloc1_src1.tag = alloc0_id;
                alloc1_src1.data = 32'b0;
                alloc1_pair_src1.ready = 1'b0;
                alloc1_pair_src1.tag = alloc0_id;
                alloc1_pair_src1.data = 32'b0;
            end
            if (decode1.use_rk && (decode1.rk == decode0.rd)) begin
                alloc1_src2.ready = 1'b0;
                alloc1_src2.tag = alloc0_id;
                alloc1_src2.data = 32'b0;
                alloc1_pair_src2.ready = 1'b0;
                alloc1_pair_src2.tag = alloc0_id;
                alloc1_pair_src2.data = 32'b0;
            end
        end

        // resolve_source has already consumed the normal wakeup buses.  Only
        // the one-cycle multiply preview remains for direct allocation issue.
        alloc0_direct_src1 = apply_mul_preview(alloc0_src1);
        alloc0_direct_src2 = apply_mul_preview(alloc0_src2);
        alloc1_direct_src1 = apply_mul_preview(alloc1_src1);
        alloc1_direct_src2 = apply_mul_preview(alloc1_src2);
    end

    always_comb begin
        alu0_dispatch_valid = 1'b0;
        alu0_dispatch_tag = '0;
        alu0_dispatch_age = '0;
        alu0_dispatch_uop = '0;
        alu0_dispatch_src1 = '0;
        alu0_dispatch_src2 = '0;
        alu1_dispatch_valid = 1'b0;
        alu1_dispatch_tag = '0;
        alu1_dispatch_age = '0;
        alu1_dispatch_uop = '0;
        alu1_dispatch_src1 = '0;
        alu1_dispatch_src2 = '0;

        if (alloc0_fire && alloc0_is_alu) begin
            if (alloc0_alu_bank) begin
                alu1_dispatch_valid = 1'b1;
                alu1_dispatch_tag = alloc0_id;
                alu1_dispatch_age = alloc0_age;
                alu1_dispatch_uop = decode0;
                alu1_dispatch_src1 = alloc0_src1;
                alu1_dispatch_src2 = alloc0_src2;
            end else begin
                alu0_dispatch_valid = 1'b1;
                alu0_dispatch_tag = alloc0_id;
                alu0_dispatch_age = alloc0_age;
                alu0_dispatch_uop = decode0;
                alu0_dispatch_src1 = alloc0_src1;
                alu0_dispatch_src2 = alloc0_src2;
            end
        end
        if (alloc1_fire && alloc1_is_alu) begin
            if (alloc1_alu_bank) begin
                alu1_dispatch_valid = 1'b1;
                alu1_dispatch_tag = alloc1_id;
                alu1_dispatch_age = alloc1_age;
                alu1_dispatch_uop = decode1;
                alu1_dispatch_src1 = alloc1_src1;
                alu1_dispatch_src2 = alloc1_src2;
            end else begin
                alu0_dispatch_valid = 1'b1;
                alu0_dispatch_tag = alloc1_id;
                alu0_dispatch_age = alloc1_age;
                alu0_dispatch_uop = decode1;
                alu0_dispatch_src1 = alloc1_src1;
                alu0_dispatch_src2 = alloc1_src2;
            end
        end
    end

    always_comb begin
        alu0_dispatch_src1_now = refresh_alu_ingress(alu0_dispatch_q.src1);
        alu0_dispatch_src2_now = refresh_alu_ingress(alu0_dispatch_q.src2);
        alu1_dispatch_src1_now = refresh_alu_ingress(alu1_dispatch_q.src1);
        alu1_dispatch_src2_now = refresh_alu_ingress(alu1_dispatch_q.src2);
    end
    assign alu0_dispatch_to_queue = alu0_dispatch_q.valid &&
        (alu0_queue_capacity != 0) && !branch_mispredict;
    assign alu1_dispatch_to_queue = alu1_dispatch_q.valid &&
        (alu1_queue_capacity != 0) && !branch_mispredict;
    // Queue insertion and retirement share an edge, so the inserted age must
    // already be relative to the post-retirement head.
    assign alu0_dispatch_queue_age = age_after_retire(
        alu0_dispatch_q.age,
        retire_count
    );
    assign alu1_dispatch_queue_age = age_after_retire(
        alu1_dispatch_q.age,
        retire_count
    );
    assign alu0_dispatch_ready = !alu0_dispatch_q.valid ||
                                 alu0_dispatch_to_queue;
    assign alu1_dispatch_ready = !alu1_dispatch_q.valid ||
                                 alu1_dispatch_to_queue;
    // Ages presented by existing queues are relative to the pre-retirement
    // head. Convert allocation ages to that domain for same-edge arbitration;
    // the execution registers subtract retire_count again at the issue edge.
    assign alloc0_direct_issue_age = alloc0_age +
        {{(ROB_INDEX_WIDTH - 1){1'b0}}, retire_count};
    assign alloc1_direct_issue_age = alloc1_age +
        {{(ROB_INDEX_WIDTH - 1){1'b0}}, retire_count};
    // Direct issue is restricted to a fully idle issue fabric. This keeps
    // older queued work ahead of the allocating pair and prevents D-cache
    // candidate/completion logic from entering the allocation critical path.
    assign store_alu_direct_issue = (alloc_count == 2) &&
        (decode0.kind == OP_STORE) && (decode1.kind == OP_ALU) &&
        alloc1_direct_src1.ready && alloc1_direct_src2.ready &&
        alu0_queue_empty && alu1_queue_empty &&
        load_queue_empty && special_queue_empty &&
        !alu0_dispatch_q.valid && !alu1_dispatch_q.valid &&
        !branch_mispredict && !branch_mispredict_now;
    assign alu_control_direct_issue = (alloc_count == 2) &&
        (decode0.kind == OP_ALU) && is_control(decode1) &&
        alloc0_direct_src1.ready && alloc0_direct_src2.ready &&
        alloc1_direct_src1.ready && alloc1_direct_src2.ready &&
        alu0_queue_empty && alu1_queue_empty &&
        load_queue_empty && special_queue_empty &&
        !alu0_dispatch_q.valid && !alu1_dispatch_q.valid &&
        !exec0_valid_q &&
        !branch_mispredict && !branch_mispredict_now;
    assign alu_pair_direct_issue = (alloc_count == 2) &&
        (decode0.kind == OP_ALU) && (decode1.kind == OP_ALU) &&
        alloc0_pair_src1.ready && alloc0_pair_src2.ready &&
        alloc1_pair_src1.ready && alloc1_pair_src2.ready &&
        alu0_queue_empty && alu1_queue_empty &&
        load_queue_empty && special_queue_empty &&
        !load_prep_valid_q &&
        !alu0_dispatch_q.valid && !alu1_dispatch_q.valid &&
        !exec0_valid_q &&
        !branch_mispredict && !branch_mispredict_now;
    assign alu0_dispatch_direct_issue = alu0_dispatch_valid &&
        ((store_alu_direct_issue && (alu0_dispatch_tag == alloc1_id)) ||
         (alu_control_direct_issue && (alu0_dispatch_tag == alloc0_id)) ||
         alu_pair_direct_issue);
    assign alu1_dispatch_direct_issue = alu1_dispatch_valid &&
        ((store_alu_direct_issue && (alu1_dispatch_tag == alloc1_id)) ||
         (alu_control_direct_issue && (alu1_dispatch_tag == alloc0_id)) ||
         alu_pair_direct_issue);
    assign alu0_dispatch_flush_kill = branch_mispredict &&
        alu0_dispatch_q.valid &&
        (alu0_dispatch_q.age > branch_age);
    assign alu1_dispatch_flush_kill = branch_mispredict &&
        alu1_dispatch_q.valid &&
        (alu1_dispatch_q.age > branch_age);

    always_ff @(posedge clk) begin
        if (!rstn) begin
            alu0_dispatch_q <= '0;
            alu1_dispatch_q <= '0;
        end else begin
            if (alu0_dispatch_q.valid) begin
                if (retire_count != 0) begin
                    alu0_dispatch_q.age <= age_after_retire(
                        alu0_dispatch_q.age,
                        retire_count
                    );
                end
                alu0_dispatch_q.src1 <= alu0_dispatch_src1_now;
                alu0_dispatch_q.src2 <= alu0_dispatch_src2_now;
            end
            if (alu1_dispatch_q.valid) begin
                if (retire_count != 0) begin
                    alu1_dispatch_q.age <= age_after_retire(
                        alu1_dispatch_q.age,
                        retire_count
                    );
                end
                alu1_dispatch_q.src1 <= alu1_dispatch_src1_now;
                alu1_dispatch_q.src2 <= alu1_dispatch_src2_now;
            end
            if (alu0_dispatch_to_queue) begin
                alu0_dispatch_q.valid <= 1'b0;
            end
            if (alu1_dispatch_to_queue) begin
                alu1_dispatch_q.valid <= 1'b0;
            end
            // Always capture the payload when this bank receives a dispatch.
            // A direct-issued uop leaves the staging entry invalid, but keeping
            // that decision on the valid bit prevents the full direct-issue
            // predicate from driving every payload register enable.
            if (alu0_dispatch_valid) begin
                alu0_dispatch_q.valid <= !alu0_dispatch_direct_issue;
                alu0_dispatch_q.tag <= alu0_dispatch_tag;
                alu0_dispatch_q.age <= alu0_dispatch_age;
                alu0_dispatch_q.uop <= alu0_dispatch_uop;
                alu0_dispatch_q.src1 <= alu0_dispatch_src1;
                alu0_dispatch_q.src2 <= alu0_dispatch_src2;
            end
            if (alu1_dispatch_valid) begin
                alu1_dispatch_q.valid <= !alu1_dispatch_direct_issue;
                alu1_dispatch_q.tag <= alu1_dispatch_tag;
                alu1_dispatch_q.age <= alu1_dispatch_age;
                alu1_dispatch_q.uop <= alu1_dispatch_uop;
                alu1_dispatch_q.src1 <= alu1_dispatch_src1;
                alu1_dispatch_q.src2 <= alu1_dispatch_src2;
            end
            if (alu0_dispatch_flush_kill) begin
                alu0_dispatch_q.valid <= 1'b0;
            end
            if (alu1_dispatch_flush_kill) begin
                alu1_dispatch_q.valid <= 1'b0;
            end
        end
    end

    assign head1_index = increment_index(head_q);
    assign head0_entry = rob_q[head_q];
    assign head1_entry = rob_q[head1_index];
    assign retire0_system = (head0_entry.uop.kind == OP_SYSTEM);
    assign retire0_store = (head0_entry.uop.kind == OP_STORE);
    assign retire1_store = (head1_entry.uop.kind == OP_STORE);
    assign store_retire_query_valid =
        ((count_q != 0) && head0_entry.valid && retire0_store) ||
        ((count_q > 1) && head1_entry.valid && !retire0_store &&
         retire1_store);
    assign store_retire_query_tag = retire0_store
        ? head0_entry.id
        : head1_entry.id;
    assign retire0_cache_match = cache_retire_bypass && head0_entry.valid &&
        (head0_entry.id == exec0_id_q);
    assign retire1_cache_match = cache_retire_bypass && head1_entry.valid &&
        (head1_entry.id == exec0_id_q);
    assign retire0_value = retire0_system
        ? system_result
        : retire0_cache_match ? exec0_cache_data_q
        : head0_entry.result;
    assign retire1_value = retire1_cache_match
        ? exec0_cache_data_q
        : head1_entry.result;

    always_comb begin
        retire0_base_ready = 1'b0;
        if ((count_q != 0) && head0_entry.valid) begin
            if (retire0_system) begin
                retire0_base_ready = mem_store_empty && system_ready;
            end else if (retire0_store) begin
                retire0_base_ready = store_retire_ready;
            end else begin
                retire0_base_ready = head0_entry.done ||
                                     retire0_cache_match;
            end
        end

        retire1_base_ready = (count_q > 1) && head1_entry.valid &&
                             (head1_entry.uop.kind != OP_SYSTEM) &&
                             (retire1_store
                                ? store_retire_ready
                                : (head1_entry.done ||
                                   retire1_cache_match));

        retire0_fire = !branch_mispredict && retire0_base_ready &&
                       (!retire0_store || mem_store_ready);
        retire1_fire = retire0_fire && retire1_base_ready &&
                       (!retire1_store ||
                        (!retire0_store && mem_store_ready));
        retire_count = {1'b0, retire0_fire} + {1'b0, retire1_fire};
    end

    assign system_valid = retire0_fire && retire0_system;
    assign mem_store_valid = (retire0_fire && retire0_store) ||
                             (retire1_fire && retire1_store);
    assign mem_store_target = store_retire_target;
    assign mem_store_addr = store_retire_addr;
    assign mem_store_be = store_retire_be;
    assign mem_store_data = store_retire_data;
    assign mem_store_cacheable = store_retire_cacheable;
    assign mem_store_empty = mem_store_lane_empty;
    assign store_order_retire_valid =
        (retire0_fire && retire0_store) ||
        (retire1_fire && retire1_store);
    assign store_order_retire_tag = (retire0_fire && retire0_store)
        ? head0_entry.id
        : head1_entry.id;

    assign load_candidate_memory_addr =
        (load_candidate_effective_addr[31:24] == 8'hbf)
            ? load_candidate_effective_addr
            : translate_data_address(load_candidate_effective_addr);
    assign load_candidate_cacheable = data_access_cacheable(
        load_candidate_effective_addr,
        load_candidate_memory_addr,
        crmd,
        dmw0,
        dmw1
    );
    assign load_fast1_match = load_wait_valid && exec1_load_wake_valid_q &&
        (load_wait_src1_tag == exec1_id_q);
    assign load_fast_chain_match = load_wait_valid && chain_preview_fresh &&
        (load_wait_src1_tag == chain_preview_tag_q);
    assign load_fast_zero_word = (load_wait_uop.mem == MEM_LD_W) &&
        (load_wait_uop.imm == 32'b0);
    // The primary ALU lane owns the direct load-address bypass. EX0 results
    // still wake the queue normally and enter the registered preparation slot.
    assign load_fast_valid = !load_prep_valid_q &&
        (load_fast1_match || load_fast_chain_match);
    assign load_fast_src1 = load_fast_chain_match
        ? chain_preview_addr_q
        : exec1_result;
    assign load_fast1_effective_addr = exec1_result + load_wait_uop.imm;
    assign load_fast1_memory_addr =
        (load_fast1_effective_addr[31:24] == 8'hbf)
            ? load_fast1_effective_addr
            : translate_data_address(load_fast1_effective_addr);
    assign load_fast1_zero_memory_addr =
        (exec1_result[31:24] == 8'hbf)
            ? exec1_result
            : translate_data_address(exec1_result);
    assign load_fast_chain_effective_addr =
        chain_preview_addr_q + load_wait_uop.imm;
    assign load_fast_chain_memory_addr =
        (load_fast_chain_effective_addr[31:24] == 8'hbf)
            ? load_fast_chain_effective_addr
            : translate_data_address(load_fast_chain_effective_addr);
    assign load_fast_effective_addr = load_fast_chain_match
        ? load_fast_chain_effective_addr
        : load_fast1_effective_addr;
    assign load_fast_memory_addr = load_fast_chain_match
        ? load_fast_chain_memory_addr
        : load_fast1_memory_addr;
    assign load_fast_cacheable = data_access_cacheable(
        load_fast_effective_addr,
        load_fast_memory_addr,
        crmd,
        dmw0,
        dmw1
    );

    assign load_follow_search_valid = load_follow_watch_valid_q &&
        !branch_mispredict && !load_completion_fresh;
    assign load_follow_search_tag = load_follow_watch_tag_q;
    assign follow_search_valid = load_follow_search_valid || mul_issue_fire;
    assign follow_search_tag = load_follow_search_valid
        ? load_follow_search_tag
        : special_candidate_tag;

    assign reserved_follow_valid = alu0_follow_valid || alu1_follow_valid;
    assign reserved_follow_tag = alu0_follow_valid
        ? alu0_follow_tag
        : alu1_follow_tag;
    assign reserved_follow_age = alu0_follow_valid
        ? alu0_follow_age
        : alu1_follow_age;
    assign reserved_follow_uop = alu0_follow_valid
        ? alu0_follow_uop
        : alu1_follow_uop;
    assign reserved_follow_src1 = alu0_follow_valid
        ? alu0_follow_src1
        : alu1_follow_src1;
    assign reserved_follow_src2 = alu0_follow_valid
        ? alu0_follow_src2
        : alu1_follow_src2;

    assign load_exec_candidate_valid = load_prep_valid_q || load_fast_valid;
    assign load_exec_candidate_from_fast = !load_prep_valid_q &&
        load_fast_valid;
    assign load_exec_candidate_tag = load_prep_valid_q
        ? load_prep_id_q
        : load_wait_tag;
    assign load_exec_candidate_uop = load_prep_valid_q
        ? load_prep_uop_q
        : load_wait_uop;
    assign load_exec_candidate_src1 = load_prep_valid_q
        ? 32'b0
        : load_fast_src1;
    assign load_exec_candidate_memory_addr = load_prep_valid_q
        ? load_prep_memory_addr_q
        : load_fast_memory_addr;
    assign load_exec_candidate_cacheable = load_prep_valid_q
        ? load_prep_cacheable_q
        : load_fast_cacheable;
    assign load_exec_candidate_age = load_prep_valid_q
        ? load_prep_age_q
        : load_wait_age;

    assign load_fast_owns_candidate = load_exec_select &&
        load_exec_candidate_from_fast && load_candidate_valid &&
        (load_candidate_tag == load_wait_tag);
    // Replacement is proven only from registered execution/cache state. This
    // keeps the live D-cache-hit -> global arbitration -> next lookup feedback
    // cone out of the synchronous BRAM address path.
    assign load_prep_replace_ready = load_prep_valid_q &&
        store_order_empty &&
        (!control_pending_q || branch_complete) &&
        (!exec0_valid_q ||
         ((exec0_uop_q.kind != OP_LOAD) &&
          !exec0_fast_cache_lookup_q) ||
         ((exec0_uop_q.kind == OP_LOAD) && exec0_cache_hit_q &&
          !exec0_fast_cache_lookup_q &&
          !exec0_cache_order_blocked_q &&
          (!mem_guard_valid_q || mem_guard_discard_q)));
    // The preparation slot has its own queue/lookup fire.  Keep this
    // independent prefetch so a ready load can backfill the slot on the same
    // edge that EX0 releases an older uop.
    assign load_prep_fill = !branch_mispredict && !branch_mispredict_now &&
        (!load_prep_valid_q || load_prep_replace_ready) &&
        load_candidate_valid &&
        !load_fast_owns_candidate;
    assign load_prep_consume = load_exec_select &&
        !load_exec_candidate_from_fast;
    assign load_prep_kill = branch_mispredict && load_prep_valid_q &&
        (load_prep_age_q > branch_age);
    assign exec0_fast_cache_response = exec0_valid_q &&
        exec0_fast_cache_lookup_q && dcache_lookup_valid;
    assign dcache_lookup_release = load_prep_consume || load_prep_kill ||
        exec0_fast_cache_response;
    assign dcache_lookup_fast_start = load_exec_select &&
        load_exec_candidate_from_fast && dcache_ready &&
        (!dcache_lookup_valid || dcache_lookup_release);
    assign load_issue_ready = load_prep_fill;
    assign load_wait_ready = load_exec_select &&
        load_exec_candidate_from_fast;
    assign exec0_memory_addr = exec0_memory_addr_q;
    assign exec0_fast_cache_hit = exec0_fast_cache_response &&
        dcache_lookup_hit;
    assign exec0_cache_data = exec0_fast_cache_hit
        ? dcache_lookup_data
        : exec0_cache_data_q;
    assign exec0_registered_cache_usable = exec0_cache_hit_q &&
        !exec0_cache_order_blocked_q;
    assign exec0_cache_usable = exec0_registered_cache_usable ||
        (exec0_fast_cache_hit && !exec0_cache_order_blocked_q);

    always_comb begin
        if (exec0_uop_q.kind == OP_LOAD) begin
            if (exec0_fast_cache_lookup_q && !dcache_lookup_valid) begin
                exec0_finish = 1'b0;
            end else if (exec0_cache_usable) begin
                exec0_finish = exec0_valid_q &&
                               (!mem_guard_valid_q ||
                                mem_guard_discard_q || mem_load_done) &&
                               exec0_load_order_ready;
            end else begin
                exec0_finish = exec0_valid_q && mem_load_ready &&
                               exec0_load_order_ready;
            end
        end else begin
            exec0_finish = exec0_valid_q;
        end
    end
    assign exec1_finish = exec1_valid_q;
    assign exec0_accept = !exec0_valid_q || exec0_finish;
    assign exec1_accept = !exec1_valid_q || exec1_finish;
    // Multiply uops launch directly into u_multiplier and never occupy EX0.
    assign exec0_done_valid = exec0_valid_q &&
                              (exec0_uop_q.kind != OP_LOAD);
    assign exec1_done_valid = exec1_valid_q;
    assign exec0_result = is_control(exec0_uop_q)
        ? exec0_uop_q.pc + 32'd4
        : exec0_alu_result;
    assign exec1_result = exec1_alu_result;
    assign exec0_wb_valid = exec0_valid_q && exec0_short_writes_q;
    assign exec1_wb_valid = exec1_done_valid && exec1_writes_q;

    assign cache_load_finish = !branch_mispredict && exec0_finish &&
        (exec0_uop_q.kind == OP_LOAD) && exec0_cache_usable;
    // Complete the architectural ROB entry at the EX0 cache-hit boundary.
    // The registered cache result remains the queue wakeup path, keeping the
    // hit data out of the global same-cycle wake network.
    assign cache_rob_complete = cache_load_finish;
    // Only a hit captured before EX0 may retire on its completion edge. A
    // fast lookup's live tag-RAM result first commits to the ROB, keeping that
    // BRAM output off the global retirement and age-update network.
    assign cache_retire_bypass = !branch_mispredict && exec0_valid_q &&
        (exec0_uop_q.kind == OP_LOAD) && exec0_registered_cache_usable &&
        (!mem_guard_valid_q || mem_guard_discard_q || mem_load_done) &&
        exec0_load_order_ready;
    // A direct cache lookup and the SRAM read are both side-effect free. Start
    // the SRAM request without waiting for the live tag result, then leave a
    // cache-hit request untracked so its eventual response is discarded.
    assign mem_load_launch = !branch_mispredict && exec0_valid_q &&
        (exec0_uop_q.kind == OP_LOAD) && mem_load_ready &&
        exec0_load_order_ready &&
        (exec0_fast_cache_lookup_q
            ? dcache_lookup_valid
            : !exec0_registered_cache_usable);
    assign mem_load_track = mem_load_launch;
    assign mem_completion_fresh = mem_load_done && mem_guard_valid_q &&
        !mem_guard_discard_q;
    assign load_completion_fresh = cache_result_valid_q ||
                                   mem_completion_fresh;
    assign mem_wb_tag = cache_result_valid_q
        ? cache_result_tag_q
        : mem_guard_tag_q;
    assign mem_wb_data = cache_result_valid_q
        ? cache_result_data_q
        : mem_load_done_data;
    assign load_completion_writes = cache_result_valid_q
        ? cache_result_writes_q
        : mem_guard_writes_q;
    assign mem_wb_valid = load_completion_fresh && load_completion_writes;
    assign mul_early_fresh = mul_early_valid && mul_guard_valid_q[0] &&
        (mul_guard_tag_q[0] == mul_early_tag);
    // The guard and product tags advance from the same issue event through
    // fixed, stall-free pipelines. Use the local guard tag for preview wake
    // routing; guard validity remains the wrong-path freshness certificate.
    assign mul_preview_wake_tag = mul_guard_tag_q[1];
    assign mul_preview_fresh = mul_preview_valid && mul_guard_valid_q[1];
    assign mul_completion_fresh = mul_out_valid &&
        mul_guard_valid_q[MUL_PIPE_LATENCY-1] &&
        (mul_guard_tag_q[MUL_PIPE_LATENCY-1] == mul_out_tag);
    // Only nonzero destinations allocate producer tags, so a fresh completion
    // is sufficient to qualify the wake event without a parallel write bit.
    assign mul_wake_valid = mul_completion_fresh;
    assign chain_preview_fresh = chain_preview_valid_q &&
        rob_q[chain_preview_tag_q[ROB_INDEX_WIDTH-1:0]].valid &&
        (rob_q[chain_preview_tag_q[ROB_INDEX_WIDTH-1:0]].id ==
         chain_preview_tag_q);
    assign chain_preview_consume = load_fast_owns_candidate &&
        load_fast_chain_match;
    // Queued ALU consumers see the registered product directly. Consumers
    // still in dispatch ingress observe the normal completion through
    // apply_wakeup, so the queue does not need a completion/preview mux.

    // A proved direct B has no architectural result, but it still contributes
    // one in-order predictor/debug event. Register the event so decode and
    // allocation do not fan out into the predictor tables or test interface.
    always_ff @(posedge clk) begin
        if (!rstn) begin
            direct_b_complete_q <= 1'b0;
            direct_b_pc_q <= 32'b0;
            direct_b_history_q <= 6'b0;
            direct_b_target_q <= 32'b0;
        end else begin
            direct_b_complete_q <= alloc0_direct_b;
            if (alloc0_direct_b) begin
                direct_b_pc_q <= decode0.pc;
                direct_b_history_q <= decode0.predicted_history;
                direct_b_target_q <= decode0.predicted_target;
            end
        end
    end

    assign branch_complete = exec0_done_valid && is_control(exec0_uop_q);
    assign branch_actual_taken = branch_taken(
        exec0_uop_q.br,
        exec0_src1_q,
        exec0_src2_q
    );
    assign branch_actual_target = (exec0_uop_q.br == BR_JIRL)
        ? exec0_src1_q + exec0_uop_q.imm
        : exec0_uop_q.pc + exec0_uop_q.imm;
    assign branch_next_pc = branch_actual_taken
        ? branch_actual_target
        : exec0_uop_q.pc + 32'd4;
    assign branch_mispredict_now = branch_complete &&
        !branch_recovery_valid_q &&
        ((branch_actual_taken != exec0_uop_q.predicted_taken) ||
         (branch_actual_taken &&
          (branch_actual_target != exec0_uop_q.predicted_target)));
    assign branch_mispredict = branch_recovery_valid_q;
    assign branch_index = branch_recovery_id_q[ROB_INDEX_WIDTH-1:0];
    assign branch_age = rob_q[branch_index].age;
    assign branch_keep_count = branch_age + 1'b1;

    always_ff @(posedge clk) begin
        if (!rstn) begin
            branch_recovery_valid_q <= 1'b0;
            branch_recovery_id_q <= '0;
            branch_recovery_pc_q <= 32'b0;
            branch_recovery_rd_we_q <= 1'b0;
            branch_recovery_rd_q <= 5'b0;
        end else begin
            branch_recovery_valid_q <= branch_mispredict_now;
            if (branch_mispredict_now) begin
                branch_recovery_id_q <= exec0_id_q;
                branch_recovery_pc_q <= branch_next_pc;
                branch_recovery_rd_we_q <= exec0_writes_q;
                branch_recovery_rd_q <= exec0_uop_q.rd;
            end
        end
    end

    // A D-cache-only CACOP still enters with an empty ROB and store path, but
    // it neither invalidates prefetched instructions nor needs to block the
    // following non-system allocation while its invalidate pulse is sampled.
    assign system_dcache_only_cacop =
        (head0_entry.uop.sys == SYS_CACOP) &&
        (head0_entry.uop.cacop_code[2:0] == 3'b001) &&
        (head0_entry.uop.cacop_code[4:3] != 2'b11);
    assign decode0_dcache_only_cacop =
        (decode0.sys == SYS_CACOP) &&
        (decode0.cacop_code[2:0] == 3'b001) &&
        (decode0.cacop_code[4:3] != 2'b11);

    always_ff @(posedge clk) begin
        if (!rstn) begin
            system_recovery_valid_q <= 1'b0;
            system_recovery_pc_q <= 32'b0;
        end else begin
            system_recovery_valid_q <= system_valid &&
                !system_dcache_only_cacop;
            if (system_valid && !system_dcache_only_cacop) begin
                system_recovery_pc_q <= head0_entry.uop.pc + 32'd4;
            end
        end
    end

    assign predictor_update_valid = branch_complete || direct_b_complete_q;
    assign predictor_update_pc = branch_complete
        ? exec0_uop_q.pc
        : direct_b_pc_q;
    assign predictor_update_history = branch_complete
        ? exec0_uop_q.predicted_history
        : direct_b_history_q;
    assign predictor_update_taken = branch_complete
        ? branch_actual_taken
        : 1'b1;
    assign predictor_update_target = branch_complete
        ? branch_actual_target
        : direct_b_target_q;

    assign frontend_flush = branch_mispredict || system_recovery_valid_q;
    assign frontend_flush_pc = branch_mispredict
        ? branch_recovery_pc_q
        : system_recovery_pc_q;

    assign branch_debug_valid_o = branch_complete || direct_b_complete_q;
    assign branch_debug_pc_o = branch_complete
        ? exec0_uop_q.pc
        : direct_b_pc_q;
    assign branch_debug_lhs_o = branch_complete ? exec0_src1_q : 32'b0;
    assign branch_debug_rhs_o = branch_complete ? exec0_src2_q : 32'b0;
    assign branch_debug_taken_o = branch_complete
        ? branch_actual_taken
        : 1'b1;

    // Store/load ordering is certified at the edge that admits a load into
    // EX0.  A blocked load may re-query while held, but the LSU and bus only
    // consume the registered certificate.  This keeps the store-address
    // comparators out of the same-cycle memory request/ready path.
    assign store_order_query_issue = issue0_to_exec &&
        (issue0_uop.kind == OP_LOAD);
    assign store_order_query_retry = exec0_valid_q &&
        (exec0_uop_q.kind == OP_LOAD) && !exec0_load_order_ready_q;
    assign store_order_query_age = store_order_query_retry
        ? exec0_age_q
        : load_prep_age_q;
    assign store_order_query_addr = store_order_query_retry
        ? exec0_memory_addr
        : load_prep_memory_addr_q;
    // Each address source is compared in parallel.  The final issue decision
    // selects only a one-bit proof and cannot pull fast-address generation
    // through the store alias comparators.
    assign store_order_candidate_ready = load_prep_valid_q
        ? store_order_query_ready
        : load_fast_chain_match
            ? load_fast_zero_word && store_order_query_chain_ready
            : load_fast1_match && load_fast_zero_word &&
              store_order_query_exec1_ready;
    assign store_order_query_permitted = store_order_query_retry
        ? store_order_query_ready
        : store_order_candidate_ready;
    // UART also requires all retired stores to have drained and the load to
    // be architectural head.  Those dynamic conditions stay outside the
    // monotonic store-order certificate.
    assign exec0_load_order_ready = exec0_load_order_ready_q &&
        ((exec0_memory_target_q != ADDR_UART) ||
         ((exec0_id_q[ROB_INDEX_WIDTH-1:0] == head_q) &&
          mem_store_empty));

    // Candidate generation is an offer, not ownership.  Keep the live cache
    // response out of the offer payload path; only the fire below may pop a
    // queue entry or admit metadata into EX0.
    assign load_candidate_eligible = load_exec_candidate_valid &&
        !(exec0_fast_cache_lookup_q && dcache_lookup_valid);
    assign mul_candidate_eligible = special_candidate_valid &&
        (special_candidate_uop.kind == OP_MUL) && mul_ready;
    assign special_candidate_eligible = special_candidate_valid &&
        (special_candidate_uop.kind != OP_MUL);
    assign choose_load_candidate = load_candidate_eligible &&
        (!special_candidate_eligible ||
         (load_exec_candidate_age <= special_candidate_age));
    // The direct load lookup and waiting-entry consume are side effects of
    // EX0 ownership, so they remain fire-qualified even though the payload
    // offer is continuously available for operand preloading.
    assign load_exec_select = !branch_mispredict &&
        !branch_mispredict_now && issue0_fire && issue0_offer_from_load;
    assign chain_capture0_dependency = alu0_dispatch_q.src1.ready
        ? alu0_dispatch_q.src2.tag
        : alu0_dispatch_q.src1.tag;
    assign chain_capture1_dependency = alu1_dispatch_q.src1.ready
        ? alu1_dispatch_q.src2.tag
        : alu1_dispatch_q.src1.tag;
    assign chain_capture0_base = alu0_dispatch_q.src1.ready
        ? alu0_dispatch_q.src1.data
        : alu0_dispatch_q.src2.data;
    assign chain_capture1_base = alu1_dispatch_q.src1.ready
        ? alu1_dispatch_q.src1.data
        : alu1_dispatch_q.src2.data;
    assign chain_capture0_and =
        (alu0_dispatch_q.uop.kind == OP_ALU) &&
        (alu0_dispatch_q.uop.alu == ALU_AND) &&
        alu0_dispatch_q.uop.use_rj && alu0_dispatch_q.uop.use_rk &&
        (alu0_dispatch_q.src1.ready != alu0_dispatch_q.src2.ready);
    assign chain_capture0_shift2 =
        (alu0_dispatch_q.uop.kind == OP_ALU) &&
        (alu0_dispatch_q.uop.alu == ALU_SLL) &&
        alu0_dispatch_q.uop.use_rj && !alu0_dispatch_q.uop.use_rk &&
        (alu0_dispatch_q.uop.imm[4:0] == 5'd2) &&
        !alu0_dispatch_q.src1.ready;
    assign chain_capture0_add =
        (alu0_dispatch_q.uop.kind == OP_ALU) &&
        (alu0_dispatch_q.uop.alu == ALU_ADD) &&
        alu0_dispatch_q.uop.use_rj && alu0_dispatch_q.uop.use_rk &&
        (alu0_dispatch_q.src1.ready != alu0_dispatch_q.src2.ready);
    assign chain_capture1_and =
        (alu1_dispatch_q.uop.kind == OP_ALU) &&
        (alu1_dispatch_q.uop.alu == ALU_AND) &&
        alu1_dispatch_q.uop.use_rj && alu1_dispatch_q.uop.use_rk &&
        (alu1_dispatch_q.src1.ready != alu1_dispatch_q.src2.ready);
    assign chain_capture1_shift2 =
        (alu1_dispatch_q.uop.kind == OP_ALU) &&
        (alu1_dispatch_q.uop.alu == ALU_SLL) &&
        alu1_dispatch_q.uop.use_rj && !alu1_dispatch_q.uop.use_rk &&
        (alu1_dispatch_q.uop.imm[4:0] == 5'd2) &&
        !alu1_dispatch_q.src1.ready;
    assign chain_capture1_add =
        (alu1_dispatch_q.uop.kind == OP_ALU) &&
        (alu1_dispatch_q.uop.alu == ALU_ADD) &&
        alu1_dispatch_q.uop.use_rj && alu1_dispatch_q.uop.use_rk &&
        (alu1_dispatch_q.src1.ready != alu1_dispatch_q.src2.ready);
    assign chain_preview_memory_addr =
        (chain_preview_addr_q[31:24] == 8'hbf)
            ? chain_preview_addr_q
            : translate_data_address(chain_preview_addr_q);
    assign chain_ext_early_read = load_early_word_chain &&
        (classify_data_target(chain_preview_memory_addr) == ADDR_EXT);
    // DMW translation preserves the SRAM word index. The bus compares [21:2]
    // with the later ordered LSU request before exposing any response.
    assign ext_early_read_valid_o =
        (load_early_word_wake1 &&
         (classify_data_target(exec1_result) == ADDR_EXT)) ||
        chain_ext_early_read;
    assign ext_early_read_addr_o = load_early_word_wake1
        ? exec1_result
        : chain_preview_memory_addr;
    // Both early-address sources describe the waiting load, not its address
    // producer.  The load ROB tag is therefore the exact adoption identity.
    assign ext_early_read_tag_o = load_wait_tag;
    // Keep a fresh EX1 dependency on EX1 when only one ALU candidate has it.
    // This avoids routing the wake result across the execution-lane boundary.
    assign alu_primary_is_queue0 = alu0_candidate_valid &&
        (!alu1_candidate_valid ||
         ((alu0_candidate_wake1_dependency !=
           alu1_candidate_wake1_dependency)
            ? alu0_candidate_wake1_dependency
            : (alu0_candidate_age <= alu1_candidate_age)));
    assign alu_exec0_fallback_valid =
        (alu0_candidate_valid && !alu0_candidate_wake1_dependency) ||
        (alu1_candidate_valid && !alu1_candidate_wake1_dependency);
    assign alu_exec0_fallback_is_queue0 =
        alu0_candidate_valid && !alu0_candidate_wake1_dependency &&
        (!(alu1_candidate_valid && !alu1_candidate_wake1_dependency) ||
         (alu0_candidate_age <= alu1_candidate_age));
    // A result produced by EX1 stays on EX1 for this issue edge. A second
    // freshly woken ALU uop would otherwise extend the EX1-to-EX0 operand path.
    assign alu_secondary_exec0_eligible = alu_primary_is_queue0
        ? !alu1_candidate_wake1_dependency
        : !alu0_candidate_wake1_dependency;
    assign alu0_chain_source_eligible = alu0_candidate_valid &&
        (alu0_candidate_uop.kind == OP_ALU) &&
        (alu0_candidate_uop.alu == ALU_XOR);
    assign alu1_chain_source_eligible = alu1_candidate_valid &&
        (alu1_candidate_uop.kind == OP_ALU) &&
        (alu1_candidate_uop.alu == ALU_XOR);
    // Each queue bank drives one tracker launch port directly. The hint is
    // non-owning, so the tracker's fixed port priority need not mirror issue
    // age ordering; both XOR uops remain queued for normal execution.
    assign chain_source0_valid = alu0_chain_source_eligible;
    assign chain_source0_tag = alu0_candidate_tag;
    assign chain_source0_xor =
        (alu0_candidate_uop.use_pc
                ? alu0_candidate_uop.pc
                : alu0_candidate_uop.use_rj
                    ? alu0_candidate_src1
                    : 32'b0) ^
           (alu0_candidate_uop.use_rk
                ? alu0_candidate_src2
                : alu0_candidate_uop.imm);
    assign chain_source1_valid = alu1_chain_source_eligible;
    assign chain_source1_tag = alu1_candidate_tag;
    assign chain_source1_xor =
        (alu1_candidate_uop.use_pc
                ? alu1_candidate_uop.pc
                : alu1_candidate_uop.use_rj
                    ? alu1_candidate_src1
                    : 32'b0) ^
           (alu1_candidate_uop.use_rk
                ? alu1_candidate_src2
                : alu1_candidate_uop.imm);

    always_comb begin
        issue0_offer_valid = 1'b0;
        issue0_offer_from_load = 1'b0;
        issue0_offer_from_special = 1'b0;
        issue0_offer_from_alu0 = 1'b0;
        issue0_offer_from_alu1 = 1'b0;
        issue0_id = '0;
        issue0_uop = '0;
        issue0_src1_now = 32'b0;
        issue0_src2_now = 32'b0;
        issue0_load_memory_addr = 32'b0;
        issue0_load_cacheable = 1'b0;
        issue0_load_cache_hit = 1'b0;
        issue0_load_cache_data = 32'b0;
        issue0_load_fast_lookup = 1'b0;
        issue0_writes = 1'b0;
        issue0_short_writes = 1'b0;
        issue1_valid = 1'b0;
        issue1_id = '0;
        issue1_age = '0;
        issue1_uop = '0;
        issue1_src1_now = 32'b0;
        issue1_src2_now = 32'b0;
        issue1_from_reserved_follow = 1'b0;
        alu0_issue_ready = 1'b0;
        alu1_issue_ready = 1'b0;
        alu0_follow_ready = 1'b0;
        alu1_follow_ready = 1'b0;
        // Multiply launches directly from the special queue and does not
        // consume either execution lane.
        special_issue_ready = mul_issue_fire;

        if (alu_pair_direct_issue) begin
            issue0_offer_valid = 1'b1;
            issue0_id = alloc0_id;
            issue0_uop = decode0;
            issue0_src1_now = alloc0_pair_src1.data;
            issue0_src2_now = alloc0_pair_src2.data;
            issue0_writes = decode0.rd_we && (decode0.rd != 5'd0);
            issue0_short_writes = issue0_writes;

            issue1_valid = 1'b1;
            issue1_id = alloc1_id;
            issue1_age = alloc1_direct_issue_age;
            issue1_uop = decode1;
            issue1_src1_now = alloc1_pair_src1.data;
            issue1_src2_now = alloc1_pair_src2.data;
        end else begin
        if (!branch_mispredict && !branch_mispredict_now &&
            reserved_follow_valid && exec1_accept) begin
            issue1_valid = 1'b1;
            issue1_id = reserved_follow_tag;
            issue1_age = reserved_follow_age;
            issue1_uop = reserved_follow_uop;
            issue1_src1_now = reserved_follow_src1;
            issue1_src2_now = reserved_follow_src2;
            issue1_from_reserved_follow = 1'b1;
            if (alu0_follow_valid) begin
                alu0_follow_ready = 1'b1;
            end else begin
                alu1_follow_ready = 1'b1;
            end
        end

        if (!branch_mispredict && !branch_mispredict_now &&
            (load_candidate_eligible || special_candidate_eligible)) begin
            issue0_offer_valid = 1'b1;
            if (choose_load_candidate) begin
                issue0_offer_from_load = 1'b1;
                issue0_id = load_exec_candidate_tag;
                issue0_uop = load_exec_candidate_uop;
                issue0_src1_now = load_exec_candidate_src1;
                issue0_src2_now = 32'b0;
                issue0_writes = load_exec_candidate_uop.rd_we &&
                    (load_exec_candidate_uop.rd != 5'd0);
                issue0_load_memory_addr = load_exec_candidate_memory_addr;
                issue0_load_cacheable = load_exec_candidate_cacheable;
                issue0_load_cache_hit = !load_exec_candidate_from_fast &&
                    dcache_lookup_valid && dcache_lookup_hit;
                issue0_load_cache_data = dcache_lookup_data;
                issue0_load_fast_lookup = dcache_lookup_fast_start;
            end else begin
                issue0_offer_from_special = 1'b1;
                issue0_id = special_candidate_tag;
                issue0_uop = special_candidate_uop;
                issue0_src1_now = special_candidate_src1;
                issue0_src2_now = special_candidate_src2;
                issue0_writes = special_candidate_writes;
                issue0_short_writes = special_candidate_short_writes;
            end

            if (!issue1_valid && exec1_accept &&
                (alu0_candidate_valid || alu1_candidate_valid)) begin
                issue1_valid = 1'b1;
                if (alu_primary_is_queue0) begin
                    issue1_id = alu0_candidate_tag;
                    issue1_age = alu0_candidate_age;
                    issue1_uop = alu0_candidate_uop;
                    issue1_src1_now = alu0_candidate_src1;
                    issue1_src2_now = alu0_candidate_src2;
                    alu0_issue_ready = 1'b1;
                end else begin
                    issue1_id = alu1_candidate_tag;
                    issue1_age = alu1_candidate_age;
                    issue1_uop = alu1_candidate_uop;
                    issue1_src1_now = alu1_candidate_src1;
                    issue1_src2_now = alu1_candidate_src2;
                    alu1_issue_ready = 1'b1;
                end
            end
        end else if (!branch_mispredict && !branch_mispredict_now &&
                     (alu0_candidate_valid || alu1_candidate_valid)) begin
            if (!issue1_valid && exec1_accept) begin
                issue1_valid = 1'b1;
                if (alu_primary_is_queue0) begin
                    issue1_id = alu0_candidate_tag;
                    issue1_age = alu0_candidate_age;
                    issue1_uop = alu0_candidate_uop;
                    issue1_src1_now = alu0_candidate_src1;
                    issue1_src2_now = alu0_candidate_src2;
                    alu0_issue_ready = 1'b1;
                end else begin
                    issue1_id = alu1_candidate_tag;
                    issue1_age = alu1_candidate_age;
                    issue1_uop = alu1_candidate_uop;
                    issue1_src1_now = alu1_candidate_src1;
                    issue1_src2_now = alu1_candidate_src2;
                    alu1_issue_ready = 1'b1;
                end

                if (alu0_candidate_valid &&
                    alu1_candidate_valid && alu_secondary_exec0_eligible) begin
                    issue0_offer_valid = 1'b1;
                    if (alu_primary_is_queue0) begin
                        issue0_offer_from_alu1 = 1'b1;
                        issue0_id = alu1_candidate_tag;
                        issue0_uop = alu1_candidate_uop;
                        issue0_src1_now = alu1_candidate_src1;
                        issue0_src2_now = alu1_candidate_src2;
                        issue0_writes = alu1_candidate_writes;
                        issue0_short_writes =
                            alu1_candidate_short_writes;
                    end else begin
                        issue0_offer_from_alu0 = 1'b1;
                        issue0_id = alu0_candidate_tag;
                        issue0_uop = alu0_candidate_uop;
                        issue0_src1_now = alu0_candidate_src1;
                        issue0_src2_now = alu0_candidate_src2;
                        issue0_writes = alu0_candidate_writes;
                        issue0_short_writes =
                            alu0_candidate_short_writes;
                    end
                end
            end else if (alu_exec0_fallback_valid) begin
                issue0_offer_valid = 1'b1;
                if (alu_exec0_fallback_is_queue0) begin
                    issue0_offer_from_alu0 = 1'b1;
                    issue0_id = alu0_candidate_tag;
                    issue0_uop = alu0_candidate_uop;
                    issue0_src1_now = alu0_candidate_src1;
                    issue0_src2_now = alu0_candidate_src2;
                    issue0_writes = alu0_candidate_writes;
                    issue0_short_writes = alu0_candidate_short_writes;
                end else begin
                    issue0_offer_from_alu1 = 1'b1;
                    issue0_id = alu1_candidate_tag;
                    issue0_uop = alu1_candidate_uop;
                    issue0_src1_now = alu1_candidate_src1;
                    issue0_src2_now = alu1_candidate_src2;
                    issue0_writes = alu1_candidate_writes;
                    issue0_short_writes = alu1_candidate_short_writes;
                end
            end
        end

        if (store_alu_direct_issue) begin
            issue1_valid = 1'b1;
            issue1_id = alloc1_id;
            issue1_age = alloc1_direct_issue_age;
            issue1_uop = decode1;
            issue1_src1_now = alloc1_direct_src1.data;
            issue1_src2_now = alloc1_direct_src2.data;
        end

        if (alu_control_direct_issue) begin
            issue0_offer_valid = 1'b1;
            issue0_id = alloc1_id;
            issue0_uop = decode1;
            issue0_src1_now = alloc1_direct_src1.data;
            issue0_src2_now = alloc1_direct_src2.data;
            issue0_writes = decode1.rd_we && (decode1.rd != 5'd0);
            issue0_short_writes = issue0_writes;

            issue1_valid = 1'b1;
            issue1_id = alloc0_id;
            issue1_age = alloc0_direct_issue_age;
            issue1_uop = decode0;
            issue1_src1_now = alloc0_direct_src1.data;
            issue1_src2_now = alloc0_direct_src2.data;
        end
        end

        // Queue ownership is the offer/accept handshake.  The issue1 path
        // may already have asserted a ready bit, so retain it when EX0 takes
        // the other ALU candidate on the same edge.
        if (issue0_offer_from_special && exec0_accept) begin
            special_issue_ready = 1'b1;
        end
        if (issue0_offer_from_alu0 && exec0_accept) begin
            alu0_issue_ready = 1'b1;
        end
        if (issue0_offer_from_alu1 && exec0_accept) begin
            alu1_issue_ready = 1'b1;
        end

    end

    assign issue0_valid = issue0_offer_valid && exec0_accept;
    assign issue0_fire = issue0_valid;
    assign issue1_fire = issue1_valid;
    assign issue0_to_exec = issue0_fire;
    assign reserved_follow_fire = issue1_fire &&
        issue1_from_reserved_follow;
    assign issue0_index = issue0_id[ROB_INDEX_WIDTH-1:0];
    assign issue1_index = issue1_id[ROB_INDEX_WIDTH-1:0];

    always_comb begin
        for (capture_index = 0; capture_index < 32;
             capture_index = capture_index + 1) begin
            checkpoint_capture_valid[capture_index] = rat_valid_q[capture_index];
            checkpoint_capture_tag[capture_index] = rat_tag_q[capture_index];
        end
        if (alloc1_control && decode0.rd_we && (decode0.rd != 5'd0)) begin
            checkpoint_capture_valid[decode0.rd] = 1'b1;
            checkpoint_capture_tag[decode0.rd] = alloc0_id;
        end
    end

    always_ff @(posedge clk) begin
        if (!rstn) begin
            load_follow_watch_valid_q <= 1'b0;
            load_follow_watch_tag_q <= '0;
            load_follow_watch_age_q <= '0;
        end else begin
            if (load_follow_watch_valid_q && (retire_count != 0)) begin
                load_follow_watch_age_q <= age_after_retire(
                    load_follow_watch_age_q,
                    retire_count
                );
            end
            if (load_completion_fresh) begin
                load_follow_watch_valid_q <= 1'b0;
            end
            if (branch_mispredict && load_follow_watch_valid_q &&
                (load_follow_watch_age_q > branch_age)) begin
                load_follow_watch_valid_q <= 1'b0;
            end
            if (load_exec_select && load_exec_candidate_uop.rd_we &&
                (load_exec_candidate_uop.rd != 5'd0) &&
                (!mem_guard_valid_q || mem_guard_discard_q ||
                 mem_load_done)) begin
                load_follow_watch_valid_q <= 1'b1;
                load_follow_watch_tag_q <= load_exec_candidate_tag;
                load_follow_watch_age_q <= age_after_retire(
                    load_exec_candidate_age,
                    retire_count
                );
            end
            if (mem_load_track && exec0_writes_q) begin
                load_follow_watch_valid_q <= 1'b1;
                load_follow_watch_tag_q <= exec0_id_q;
                load_follow_watch_age_q <= age_after_retire(
                    exec0_age_q,
                    retire_count
                );
            end
        end
    end

    always_ff @(posedge clk) begin
        if (!rstn) begin
            cache_result_valid_q <= 1'b0;
            cache_result_tag_q <= '0;
            cache_result_age_q <= '0;
            cache_result_writes_q <= 1'b0;
            cache_result_data_q <= 32'b0;
        end else begin
            cache_result_valid_q <= 1'b0;
            if (cache_result_valid_q && (retire_count != 0)) begin
                cache_result_age_q <= age_after_retire(
                    cache_result_age_q,
                    retire_count
                );
            end
            if (branch_mispredict && cache_result_valid_q &&
                (cache_result_age_q > branch_age)) begin
                cache_result_valid_q <= 1'b0;
            end
            if (cache_load_finish) begin
                cache_result_valid_q <= 1'b1;
                cache_result_tag_q <= exec0_id_q;
                cache_result_age_q <= age_after_retire(
                    exec0_age_q,
                    retire_count
                );
                cache_result_writes_q <= exec0_writes_q;
                cache_result_data_q <= exec0_cache_data;
            end
        end
    end

    always_ff @(posedge clk) begin
        if (!rstn) begin
            mem_guard_valid_q <= 1'b0;
            mem_guard_discard_q <= 1'b0;
            mem_guard_tag_q <= '0;
            mem_guard_age_q <= '0;
            mem_guard_writes_q <= 1'b0;
            mem_guard_fill_q <= 1'b0;
            mem_guard_addr_q <= 32'b0;
        end else begin
            if (mem_guard_valid_q && (retire_count != 0)) begin
                mem_guard_age_q <= age_after_retire(
                    mem_guard_age_q,
                    retire_count
                );
            end
            if (mem_load_done) begin
                mem_guard_valid_q <= 1'b0;
                mem_guard_discard_q <= 1'b0;
            end
            if (branch_mispredict && mem_guard_valid_q &&
                (mem_guard_age_q > branch_age)) begin
                mem_guard_valid_q <= 1'b0;
                mem_guard_discard_q <= 1'b0;
            end
            if (mem_load_track) begin
                mem_guard_valid_q <= 1'b1;
                mem_guard_discard_q <= exec0_fast_cache_hit;
                mem_guard_tag_q <= exec0_id_q;
                mem_guard_age_q <= age_after_retire(
                    exec0_age_q,
                    retire_count
                );
                mem_guard_writes_q <= exec0_writes_q;
                mem_guard_fill_q <= exec0_memory_cacheable_q &&
                    (exec0_uop_q.mem == MEM_LD_W);
                mem_guard_addr_q <= exec0_memory_addr;
            end
        end
    end

    always_ff @(posedge clk) begin
        if (!rstn) begin
            mul_guard_valid_q <= '0;
            for (mul_stage = 0; mul_stage < MUL_PIPE_LATENCY;
                 mul_stage = mul_stage + 1) begin
                mul_guard_tag_q[mul_stage] <= '0;
                mul_guard_age_q[mul_stage] <= '0;
            end
        end else begin
            mul_guard_valid_q[0] <= mul_issue_fire;
            mul_guard_tag_q[0] <= special_candidate_tag;
            mul_guard_age_q[0] <= age_after_retire(
                special_candidate_age,
                retire_count
            );
            for (mul_stage = 1; mul_stage < MUL_PIPE_LATENCY;
                 mul_stage = mul_stage + 1) begin
                mul_guard_valid_q[mul_stage] <=
                    mul_guard_valid_q[mul_stage-1] &&
                    !(branch_mispredict &&
                      (mul_guard_age_q[mul_stage-1] > branch_age));
                mul_guard_tag_q[mul_stage] <= mul_guard_tag_q[mul_stage-1];
                mul_guard_age_q[mul_stage] <= age_after_retire(
                    mul_guard_age_q[mul_stage-1],
                    retire_count
                );
            end
        end
    end

    // Keep the non-owning address hint until its matching load takes normal
    // execution ownership. This lets a request blocked by a store use the
    // following write-to-read handoff without changing bus priority.
    always_ff @(posedge clk) begin
        if (!rstn) begin
            chain_preview_valid_q <= 1'b0;
            chain_preview_tag_q <= '0;
            chain_preview_addr_q <= 32'b0;
        end else begin
            if (branch_mispredict || branch_mispredict_now ||
                (chain_preview_valid_q && !chain_preview_fresh) ||
                chain_preview_consume) begin
                chain_preview_valid_q <= 1'b0;
            end
            if (!branch_mispredict && !branch_mispredict_now &&
                chain_preview_launch_valid) begin
                chain_preview_valid_q <= 1'b1;
                chain_preview_tag_q <= chain_preview_launch_tag;
                chain_preview_addr_q <= chain_preview_launch_addr;
            end
        end
    end

    always_ff @(posedge clk) begin
        if (!rstn) begin
            head_q <= '0;
            tail_q <= '0;
            count_q <= '0;
            checkpoint_valid_q <= 1'b0;
            checkpoint_branch_id_q <= '0;
            control_pending_q <= 1'b0;
            serial_pending_q <= 1'b0;
            system_src1_q <= 32'b0;
            system_src2_q <= 32'b0;
            exec0_valid_q <= 1'b0;
            exec0_writes_q <= 1'b0;
            exec0_short_writes_q <= 1'b0;
            exec0_alu0_wake_valid_q <= 1'b0;
            exec0_alu1_wake_valid_q <= 1'b0;
            exec0_id_q <= '0;
            exec0_age_q <= '0;
            exec0_uop_q <= '0;
            exec0_src1_q <= 32'b0;
            exec0_src2_q <= 32'b0;
            exec0_alu_lhs_q <= 32'b0;
            exec0_alu_rhs_q <= 32'b0;
            exec0_memory_addr_q <= 32'b0;
            exec0_memory_target_q <= ADDR_BASE;
            exec0_memory_cacheable_q <= 1'b0;
            exec0_cache_hit_q <= 1'b0;
            exec0_cache_data_q <= 32'b0;
            exec0_cache_order_blocked_q <= 1'b0;
            exec0_fast_cache_lookup_q <= 1'b0;
            exec0_load_order_ready_q <= 1'b0;
            load_prep_valid_q <= 1'b0;
            load_prep_id_q <= '0;
            load_prep_age_q <= '0;
            load_prep_uop_q <= '0;
            load_prep_memory_addr_q <= 32'b0;
            load_prep_cacheable_q <= 1'b0;
            exec1_valid_q <= 1'b0;
            exec1_writes_q <= 1'b0;
            exec1_load_wake_valid_q <= 1'b0;
            exec1_id_q <= '0;
            exec1_age_q <= '0;
            exec1_uop_q <= '0;
            exec1_src1_q <= 32'b0;
            exec1_src2_q <= 32'b0;
            exec1_alu_lhs_q <= 32'b0;
            exec1_alu_rhs_q <= 32'b0;
            trace0_valid_o <= 1'b0;
            trace0_rd_o <= 5'b0;
            trace0_data_o <= 32'b0;
            trace1_valid_o <= 1'b0;
            trace1_rd_o <= 5'b0;
            trace1_data_o <= 32'b0;
            checkpoint_cleanup0_valid_q <= 1'b0;
            checkpoint_cleanup0_rd_q <= 5'b0;
            checkpoint_cleanup0_tag_q <= '0;
            checkpoint_cleanup1_valid_q <= 1'b0;
            checkpoint_cleanup1_rd_q <= 5'b0;
            checkpoint_cleanup1_tag_q <= '0;
            for (i = 0; i < ROB_DEPTH; i = i + 1) begin
                rob_q[i] <= '0;
                slot_epoch_q[i] <= 1'b0;
            end
            for (i = 0; i < 32; i = i + 1) begin
                regs_q[i] <= 32'b0;
                rat_valid_q[i] <= 1'b0;
                rat_tag_q[i] <= '0;
                checkpoint_rat_valid_q[i] <= 1'b0;
                checkpoint_rat_tag_q[i] <= '0;
            end
        end else begin
            regs_q[0] <= 32'b0;
            trace0_valid_o <= 1'b0;
            trace1_valid_o <= 1'b0;
            checkpoint_cleanup0_valid_q <= retire0_fire &&
                head0_entry.uop.rd_we && (head0_entry.uop.rd != 5'd0);
            checkpoint_cleanup0_rd_q <= head0_entry.uop.rd;
            checkpoint_cleanup0_tag_q <= head0_entry.id;
            checkpoint_cleanup1_valid_q <= retire1_fire &&
                head1_entry.uop.rd_we && (head1_entry.uop.rd != 5'd0);
            checkpoint_cleanup1_rd_q <= head1_entry.uop.rd;
            checkpoint_cleanup1_tag_q <= head1_entry.id;
            for (i = 0; i < ROB_DEPTH; i = i + 1) begin
                if (rob_q[i].valid && (retire_count != 0)) begin
                    rob_q[i].age <= age_after_retire(
                        rob_q[i].age,
                        retire_count
                    );
                end
            end

            if (load_prep_valid_q && (retire_count != 0)) begin
                load_prep_age_q <= age_after_retire(
                    load_prep_age_q,
                    retire_count
                );
            end
            if (load_prep_consume || load_prep_kill) begin
                load_prep_valid_q <= 1'b0;
            end
            if (load_prep_fill) begin
                load_prep_valid_q <= 1'b1;
                load_prep_id_q <= load_candidate_tag;
                load_prep_age_q <= age_after_retire(
                    load_candidate_age,
                    retire_count
                );
                load_prep_uop_q <= load_candidate_uop;
                load_prep_memory_addr_q <= load_candidate_memory_addr;
                load_prep_cacheable_q <= load_candidate_cacheable;
            end

            if (exec0_done_valid) begin
                rob_q[exec0_id_q[ROB_INDEX_WIDTH-1:0]].done <= 1'b1;
                rob_q[exec0_id_q[ROB_INDEX_WIDTH-1:0]].result <= exec0_result;
            end
            if (exec1_done_valid) begin
                rob_q[exec1_id_q[ROB_INDEX_WIDTH-1:0]].done <= 1'b1;
                rob_q[exec1_id_q[ROB_INDEX_WIDTH-1:0]].result <= exec1_result;
            end
            if (load_completion_fresh &&
                rob_q[mem_wb_tag[ROB_INDEX_WIDTH-1:0]].valid &&
                (rob_q[mem_wb_tag[ROB_INDEX_WIDTH-1:0]].id == mem_wb_tag)) begin
                rob_q[mem_wb_tag[ROB_INDEX_WIDTH-1:0]].done <= 1'b1;
                rob_q[mem_wb_tag[ROB_INDEX_WIDTH-1:0]].result <= mem_wb_data;
            end
            if (cache_rob_complete) begin
                rob_q[exec0_id_q[ROB_INDEX_WIDTH-1:0]].done <= 1'b1;
                rob_q[exec0_id_q[ROB_INDEX_WIDTH-1:0]].result <=
                    exec0_cache_data;
            end
            if (mul_early_fresh) begin
                rob_q[mul_early_tag[ROB_INDEX_WIDTH-1:0]].done <= 1'b1;
                rob_q[mul_early_tag[ROB_INDEX_WIDTH-1:0]].result <=
                    mul_early_data;
            end

            if (exec0_finish) begin
                exec0_valid_q <= 1'b0;
                exec0_alu0_wake_valid_q <= 1'b0;
                exec0_alu1_wake_valid_q <= 1'b0;
                exec0_cache_order_blocked_q <= 1'b0;
                exec0_fast_cache_lookup_q <= 1'b0;
                exec0_load_order_ready_q <= 1'b0;
            end
            if (store_order_query_retry) begin
                exec0_load_order_ready_q <= store_order_query_permitted;
            end
            if (exec0_fast_cache_response) begin
                exec0_cache_hit_q <= dcache_lookup_hit;
                exec0_cache_data_q <= dcache_lookup_data;
                exec0_fast_cache_lookup_q <= 1'b0;
            end
            if (exec0_valid_q && (retire_count != 0)) begin
                exec0_age_q <= age_after_retire(exec0_age_q, retire_count);
            end
            if (load_exec_select) begin
                exec0_age_q <= age_after_retire(
                    load_exec_candidate_age,
                    retire_count
                );
            end
            if (issue0_to_exec) begin
                exec0_valid_q <= 1'b1;
                exec0_alu0_wake_valid_q <= issue0_short_writes;
                exec0_alu1_wake_valid_q <= issue0_short_writes;
                exec0_writes_q <= issue0_writes;
                exec0_id_q <= issue0_id;
                exec0_uop_q <= issue0_uop;
                exec0_src1_q <= issue0_src1_now;
                exec0_src2_q <= issue0_src2_now;
                exec0_memory_addr_q <= issue0_load_memory_addr;
                exec0_memory_target_q <= classify_data_target(
                    issue0_load_memory_addr
                );
                exec0_memory_cacheable_q <= issue0_load_cacheable;
                exec0_cache_hit_q <= issue0_load_cache_hit;
                exec0_cache_data_q <= issue0_load_cache_data;
                // A lookup started before store ordering was certified must
                // not become usable merely because the older store retires
                // before the cache response arrives.  Such a load replays
                // through the memory lane and its store-buffer forwarding.
                exec0_cache_order_blocked_q <= store_order_query_issue &&
                    !store_order_query_permitted;
                exec0_fast_cache_lookup_q <= issue0_to_exec &&
                    issue0_load_fast_lookup;
                exec0_load_order_ready_q <= store_order_query_issue &&
                    store_order_query_permitted;
            end
            // Operand data is a speculative, side-effect-free offer.  It may
            // be preloaded while EX0 is occupied; ID/uop/cache/order state
            // above remains strictly fire-qualified.
            if (issue0_offer_valid) begin
                exec0_alu_lhs_q <= issue0_uop.use_pc
                    ? issue0_uop.pc
                    : issue0_uop.use_rj ? issue0_src1_now : 32'b0;
                exec0_alu_rhs_q <= issue0_uop.use_rk
                    ? issue0_src2_now
                    : issue0_uop.imm;
            end
            if (issue0_to_exec) begin
                exec0_short_writes_q <= issue0_short_writes;
            end
            exec1_valid_q <= issue1_fire;
            exec1_writes_q <= issue1_fire && issue1_uop.rd_we &&
                              (issue1_uop.rd != 5'd0);
            exec1_load_wake_valid_q <= issue1_fire && issue1_uop.rd_we &&
                                       (issue1_uop.rd != 5'd0);
            exec1_id_q <= issue1_id;
            exec1_age_q <= age_after_retire(issue1_age, retire_count);
            exec1_uop_q <= issue1_uop;
            exec1_src1_q <= issue1_src1_now;
            exec1_src2_q <= issue1_src2_now;
            exec1_alu_lhs_q <= issue1_uop.use_pc
                ? issue1_uop.pc
                : issue1_uop.use_rj ? issue1_src1_now : 32'b0;
            exec1_alu_rhs_q <= issue1_uop.use_rk
                ? issue1_src2_now
                : issue1_uop.imm;

            if (system_recovery_valid_q) begin
                serial_pending_q <= 1'b0;
            end

            if (retire0_fire) begin
                rob_q[head_q].valid <= 1'b0;
                if (head0_entry.uop.rd_we && (head0_entry.uop.rd != 5'd0)) begin
                    regs_q[head0_entry.uop.rd] <= retire0_value;
                    trace0_valid_o <= 1'b1;
                    trace0_rd_o <= head0_entry.uop.rd;
                    trace0_data_o <= retire0_value;
                    if (rat_valid_q[head0_entry.uop.rd] &&
                        (rat_tag_q[head0_entry.uop.rd] == head0_entry.id)) begin
                        rat_valid_q[head0_entry.uop.rd] <= 1'b0;
                    end
                end
            end
            if (retire1_fire) begin
                rob_q[head1_index].valid <= 1'b0;
                if (head1_entry.uop.rd_we && (head1_entry.uop.rd != 5'd0)) begin
                    regs_q[head1_entry.uop.rd] <= retire1_value;
                    trace1_valid_o <= 1'b1;
                    trace1_rd_o <= head1_entry.uop.rd;
                    trace1_data_o <= retire1_value;
                    if (rat_valid_q[head1_entry.uop.rd] &&
                        (rat_tag_q[head1_entry.uop.rd] == head1_entry.id)) begin
                        rat_valid_q[head1_entry.uop.rd] <= 1'b0;
                    end
                end
            end
            if (checkpoint_valid_q && checkpoint_cleanup0_valid_q &&
                checkpoint_rat_valid_q[checkpoint_cleanup0_rd_q] &&
                (checkpoint_rat_tag_q[checkpoint_cleanup0_rd_q] ==
                 checkpoint_cleanup0_tag_q)) begin
                checkpoint_rat_valid_q[checkpoint_cleanup0_rd_q] <= 1'b0;
            end
            if (checkpoint_valid_q && checkpoint_cleanup1_valid_q &&
                checkpoint_rat_valid_q[checkpoint_cleanup1_rd_q] &&
                (checkpoint_rat_tag_q[checkpoint_cleanup1_rd_q] ==
                 checkpoint_cleanup1_tag_q)) begin
                checkpoint_rat_valid_q[checkpoint_cleanup1_rd_q] <= 1'b0;
            end

            if (alloc0_fire) begin
                rob_q[alloc0_index].valid <= 1'b1;
                rob_q[alloc0_index].done <= decode0.illegal ||
                    (decode0.kind == OP_SYSTEM) || alloc0_direct_b;
                rob_q[alloc0_index].id <= alloc0_id;
                rob_q[alloc0_index].age <= alloc0_age;
                rob_q[alloc0_index].uop <= decode0;
                rob_q[alloc0_index].result <= 32'b0;
                slot_epoch_q[alloc0_index] <= ~slot_epoch_q[alloc0_index];
                if (decode0.rd_we && (decode0.rd != 5'd0)) begin
                    rat_valid_q[decode0.rd] <= 1'b1;
                    rat_tag_q[decode0.rd] <= alloc0_id;
                end
                if (decode0.serializing) begin
                    serial_pending_q <= !decode0_dcache_only_cacop;
                    system_src1_q <= alloc0_src1.data;
                    system_src2_q <= alloc0_src2.data;
                end
            end
            if (alloc1_fire) begin
                rob_q[alloc1_index].valid <= 1'b1;
                rob_q[alloc1_index].done <= decode1.illegal ||
                    (decode1.kind == OP_SYSTEM);
                rob_q[alloc1_index].id <= alloc1_id;
                rob_q[alloc1_index].age <= alloc1_age;
                rob_q[alloc1_index].uop <= decode1;
                rob_q[alloc1_index].result <= 32'b0;
                slot_epoch_q[alloc1_index] <= ~slot_epoch_q[alloc1_index];
                if (decode1.rd_we && (decode1.rd != 5'd0)) begin
                    rat_valid_q[decode1.rd] <= 1'b1;
                    rat_tag_q[decode1.rd] <= alloc1_id;
                end
            end

            if (allocate_branch) begin
                checkpoint_valid_q <= 1'b1;
                checkpoint_branch_id_q <= allocated_branch_id;
                control_pending_q <= 1'b1;
                for (i = 0; i < 32; i = i + 1) begin
                    checkpoint_rat_valid_q[i] <= checkpoint_capture_valid[i];
                    checkpoint_rat_tag_q[i] <= checkpoint_capture_tag[i];
                end
            end

            if (branch_complete && !branch_mispredict_now) begin
                checkpoint_valid_q <= 1'b0;
                control_pending_q <= 1'b0;
            end

            if (branch_mispredict) begin
                exec0_valid_q <= 1'b0;
                exec1_valid_q <= 1'b0;
                tail_q <= increment_index(branch_index);
                count_q <= branch_keep_count;
                checkpoint_valid_q <= 1'b0;
                control_pending_q <= 1'b0;
                serial_pending_q <= 1'b0;
                for (i = 0; i < ROB_DEPTH; i = i + 1) begin
                    if (rob_q[i].valid && (rob_q[i].age > branch_age)) begin
                        rob_q[i].valid <= 1'b0;
                    end
                end
                for (i = 0; i < 32; i = i + 1) begin
                    rat_valid_q[i] <= checkpoint_rat_valid_q[i];
                    rat_tag_q[i] <= checkpoint_rat_tag_q[i];
                end
                if (checkpoint_cleanup0_valid_q &&
                    checkpoint_rat_valid_q[checkpoint_cleanup0_rd_q] &&
                    (checkpoint_rat_tag_q[checkpoint_cleanup0_rd_q] ==
                     checkpoint_cleanup0_tag_q)) begin
                    rat_valid_q[checkpoint_cleanup0_rd_q] <= 1'b0;
                end
                if (checkpoint_cleanup1_valid_q &&
                    checkpoint_rat_valid_q[checkpoint_cleanup1_rd_q] &&
                    (checkpoint_rat_tag_q[checkpoint_cleanup1_rd_q] ==
                     checkpoint_cleanup1_tag_q)) begin
                    rat_valid_q[checkpoint_cleanup1_rd_q] <= 1'b0;
                end
                if (branch_recovery_rd_we_q) begin
                    rat_valid_q[branch_recovery_rd_q] <= 1'b1;
                    rat_tag_q[branch_recovery_rd_q] <= branch_recovery_id_q;
                end
            end else begin
                head_q <= add_index(head_q, retire_count);
                tail_q <= add_index(tail_q, alloc_count);
                count_q <= count_q + alloc_count - retire_count;
            end
        end
    end
endmodule
