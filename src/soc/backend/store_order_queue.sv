`timescale 1ns / 1ps

module store_order_queue #(
    parameter integer DEPTH = 4,
    parameter integer TAG_WIDTH = 5,
    parameter integer ROB_INDEX_WIDTH = 4
) (
    input  logic                       clk,
    input  logic                       rstn,

    input  logic [1:0]                 retire_count_i,
    input  logic                       flush_valid_i,
    input  logic [ROB_INDEX_WIDTH:0]   flush_age_i,

    input  logic                       alloc0_valid_i,
    input  logic [TAG_WIDTH-1:0]       alloc0_tag_i,
    input  logic [ROB_INDEX_WIDTH:0]   alloc0_age_i,
    input  newcore_types::mem_op_e     alloc0_mem_i,
    input  logic                       alloc0_base_ready_i,
    input  logic [TAG_WIDTH-1:0]       alloc0_base_tag_i,
    input  logic [31:0]                alloc0_base_data_i,
    input  logic                       alloc0_value_ready_i,
    input  logic [TAG_WIDTH-1:0]       alloc0_value_tag_i,
    input  logic [31:0]                alloc0_value_data_i,
    input  logic [31:0]                alloc0_imm_i,
    input  logic                       alloc1_valid_i,
    input  logic [TAG_WIDTH-1:0]       alloc1_tag_i,
    input  logic [ROB_INDEX_WIDTH:0]   alloc1_age_i,
    input  newcore_types::mem_op_e     alloc1_mem_i,
    input  logic                       alloc1_base_ready_i,
    input  logic [TAG_WIDTH-1:0]       alloc1_base_tag_i,
    input  logic [31:0]                alloc1_base_data_i,
    input  logic                       alloc1_value_ready_i,
    input  logic [TAG_WIDTH-1:0]       alloc1_value_tag_i,
    input  logic [31:0]                alloc1_value_data_i,
    input  logic [31:0]                alloc1_imm_i,
    output logic [1:0]                 alloc_capacity_o,

    input  logic                       retire_query_valid_i,
    input  logic [TAG_WIDTH-1:0]       retire_query_tag_i,
    output logic                       retire_ready_o,
    output logic [31:0]                retire_addr_o,
    output newcore_types::addr_target_e retire_target_o,
    output logic                       retire_cacheable_o,
    output logic [3:0]                 retire_be_o,
    output logic [31:0]                retire_data_o,
    input  logic                       retire_valid_i,
    input  logic [TAG_WIDTH-1:0]       retire_tag_i,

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

    input  logic [31:0]                crmd_i,
    input  logic [31:0]                dmw0_i,
    input  logic [31:0]                dmw1_i,

    input  logic                       query_valid_i,
    input  logic [ROB_INDEX_WIDTH:0]   query_age_i,
    input  logic [31:0]                query_addr_i,
    output logic                       query_ready_o,

    input  logic                       query1_valid_i,
    input  logic [ROB_INDEX_WIDTH:0]   query1_age_i,
    input  logic [31:0]                query1_addr_i,
    output logic                       query1_ready_o,

    input  logic                       query2_valid_i,
    input  logic [ROB_INDEX_WIDTH:0]   query2_age_i,
    input  logic [31:0]                query2_addr_i,
    output logic                       query2_ready_o,

    output logic                       empty_o
);
    import newcore_types::*;

    localparam integer SLOT_WIDTH = $clog2(DEPTH);

    typedef struct packed {
        logic                 valid;
        logic [TAG_WIDTH-1:0] tag;
        logic [ROB_INDEX_WIDTH:0] age;
        mem_op_e              mem;
        logic                 base_ready;
        logic [TAG_WIDTH-1:0] base_tag;
        logic [31:0]          base_data;
        logic                 value_ready;
        logic [TAG_WIDTH-1:0] value_tag;
        logic [31:0]          value_data;
        logic [31:0]          imm;
        logic                 addr_ready;
        logic [31:0]          addr;
        addr_target_e         target;
        logic                 cacheable;
        logic                 payload_ready;
        logic [3:0]           be;
        logic [31:0]          data;
    } store_entry_t;

    store_entry_t entries_q [DEPTH-1:0];
    logic         base_ready_now [DEPTH-1:0];
    logic [31:0]  base_data_now [DEPTH-1:0];
    logic         value_ready_now [DEPTH-1:0];
    logic [31:0]  value_data_now [DEPTH-1:0];
    logic [3:0]   base_wake_match [DEPTH-1:0];
    logic [3:0]   value_wake_match [DEPTH-1:0];
    logic [31:0]  effective_addr_now [DEPTH-1:0];
    logic [31:0]  translated_addr_now [DEPTH-1:0];
    logic [ROB_INDEX_WIDTH:0] entry_age [DEPTH-1:0];
    logic [ROB_INDEX_WIDTH:0] query_age;
    logic [ROB_INDEX_WIDTH:0] flush_age;
    logic [DEPTH-1:0] query_block;
    logic [DEPTH-1:0] query1_block;
    logic [DEPTH-1:0] query2_block;
    logic [DEPTH-1:0] retire_match;
    logic [1:0] retire_target_bits;
    logic [SLOT_WIDTH-1:0] alloc0_slot;
    logic [SLOT_WIDTH-1:0] alloc1_slot;
    logic [SLOT_WIDTH-1:0] alloc1_target;
    integer available_slots;
    integer free_slot;
    integer wake_slot;
    integer query_slot;
    integer retire_slot;
    integer state_slot;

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

    function automatic logic [31:0] translate_address(
        input logic [31:0] address
    );
        begin
            translate_address = translate_virtual_address(
                address,
                crmd_i,
                dmw0_i,
                dmw1_i
            );
        end
    endfunction

    function automatic logic [3:0] make_store_be(
        input mem_op_e mem,
        input logic [1:0] offset
    );
        unique case (mem)
            MEM_ST_B: make_store_be = 4'b0001 << offset;
            MEM_ST_H: make_store_be = offset[1] ? 4'b1100 : 4'b0011;
            default:  make_store_be = 4'b1111;
        endcase
    endfunction

    function automatic logic [31:0] make_store_data(
        input mem_op_e mem,
        input logic [1:0] offset,
        input logic [31:0] value
    );
        unique case (mem)
            MEM_ST_B: make_store_data = {4{value[7:0]}} << (offset * 8);
            MEM_ST_H: make_store_data = offset[1]
                ? {value[15:0], 16'b0}
                : {16'b0, value[15:0]};
            default: make_store_data = value;
        endcase
    endfunction

    assign alloc1_target = alloc0_valid_i ? alloc1_slot : alloc0_slot;

    always_comb begin
        available_slots = 0;
        alloc0_slot = '0;
        alloc1_slot = '0;
        for (free_slot = 0; free_slot < DEPTH; free_slot = free_slot + 1) begin
            if (!entries_q[free_slot].valid) begin
                if (available_slots == 0) begin
                    alloc0_slot = free_slot[SLOT_WIDTH-1:0];
                end else if (available_slots == 1) begin
                    alloc1_slot = free_slot[SLOT_WIDTH-1:0];
                end
                available_slots = available_slots + 1;
            end
        end
        if (available_slots >= 2) begin
            alloc_capacity_o = 2'd2;
        end else begin
            alloc_capacity_o = available_slots[1:0];
        end
    end

    always_comb begin
        for (wake_slot = 0; wake_slot < DEPTH;
             wake_slot = wake_slot + 1) begin
            base_wake_match[wake_slot][0] = wake0_valid_i &&
                (entries_q[wake_slot].base_tag == wake0_tag_i);
            base_wake_match[wake_slot][1] = wake1_valid_i &&
                (entries_q[wake_slot].base_tag == wake1_tag_i);
            base_wake_match[wake_slot][2] = wake2_valid_i &&
                (entries_q[wake_slot].base_tag == wake2_tag_i);
            base_wake_match[wake_slot][3] = wake3_valid_i &&
                (entries_q[wake_slot].base_tag == wake3_tag_i);
            value_wake_match[wake_slot][0] = wake0_valid_i &&
                (entries_q[wake_slot].value_tag == wake0_tag_i);
            value_wake_match[wake_slot][1] = wake1_valid_i &&
                (entries_q[wake_slot].value_tag == wake1_tag_i);
            value_wake_match[wake_slot][2] = wake2_valid_i &&
                (entries_q[wake_slot].value_tag == wake2_tag_i);
            value_wake_match[wake_slot][3] = wake3_valid_i &&
                (entries_q[wake_slot].value_tag == wake3_tag_i);

            base_ready_now[wake_slot] = entries_q[wake_slot].base_ready;
            base_data_now[wake_slot] = entries_q[wake_slot].base_data;
            if (!entries_q[wake_slot].base_ready) begin
                if (base_wake_match[wake_slot][0]) begin
                    base_ready_now[wake_slot] = 1'b1;
                    base_data_now[wake_slot] = wake0_data_i;
                end else if (base_wake_match[wake_slot][1]) begin
                    base_ready_now[wake_slot] = 1'b1;
                    base_data_now[wake_slot] = wake1_data_i;
                end else if (base_wake_match[wake_slot][2]) begin
                    base_ready_now[wake_slot] = 1'b1;
                    base_data_now[wake_slot] = wake2_data_i;
                end else if (base_wake_match[wake_slot][3]) begin
                    base_ready_now[wake_slot] = 1'b1;
                    base_data_now[wake_slot] = wake3_data_i;
                end
            end

            value_ready_now[wake_slot] = entries_q[wake_slot].value_ready;
            value_data_now[wake_slot] = entries_q[wake_slot].value_data;
            if (!entries_q[wake_slot].value_ready) begin
                if (value_wake_match[wake_slot][0]) begin
                    value_ready_now[wake_slot] = 1'b1;
                    value_data_now[wake_slot] = wake0_data_i;
                end else if (value_wake_match[wake_slot][1]) begin
                    value_ready_now[wake_slot] = 1'b1;
                    value_data_now[wake_slot] = wake1_data_i;
                end else if (value_wake_match[wake_slot][2]) begin
                    value_ready_now[wake_slot] = 1'b1;
                    value_data_now[wake_slot] = wake2_data_i;
                end else if (value_wake_match[wake_slot][3]) begin
                    value_ready_now[wake_slot] = 1'b1;
                    value_data_now[wake_slot] = wake3_data_i;
                end
            end

            effective_addr_now[wake_slot] =
                entries_q[wake_slot].base_data + entries_q[wake_slot].imm;
            translated_addr_now[wake_slot] = translate_address(
                effective_addr_now[wake_slot]
            );
        end
    end

    always_comb begin
        query_age = query_age_i;
        flush_age = flush_age_i;
        empty_o = 1'b1;
        for (query_slot = 0; query_slot < DEPTH;
             query_slot = query_slot + 1) begin
            entry_age[query_slot] = entries_q[query_slot].age;
            if (entries_q[query_slot].valid) begin
                empty_o = 1'b0;
            end
            query_block[query_slot] = query_valid_i &&
                entries_q[query_slot].valid &&
                (entry_age[query_slot] < query_age) &&
                (!entries_q[query_slot].addr_ready ||
                 (entries_q[query_slot].target == ADDR_UART) ||
                 ((entries_q[query_slot].target[0] == query_addr_i[22]) &&
                  (entries_q[query_slot].addr[21:2] ==
                   query_addr_i[21:2])));
            query1_block[query_slot] = query1_valid_i &&
                entries_q[query_slot].valid &&
                (entry_age[query_slot] < query1_age_i) &&
                (!entries_q[query_slot].addr_ready ||
                 (entries_q[query_slot].target == ADDR_UART) ||
                 ((entries_q[query_slot].target[0] == query1_addr_i[22]) &&
                  (entries_q[query_slot].addr[21:2] ==
                   query1_addr_i[21:2])));
            query2_block[query_slot] = query2_valid_i &&
                entries_q[query_slot].valid &&
                (entry_age[query_slot] < query2_age_i) &&
                (!entries_q[query_slot].addr_ready ||
                 (entries_q[query_slot].target == ADDR_UART) ||
                 ((entries_q[query_slot].target[0] == query2_addr_i[22]) &&
                  (entries_q[query_slot].addr[21:2] ==
                   query2_addr_i[21:2])));
        end
        query_ready_o = !(|query_block);
        query1_ready_o = !(|query1_block);
        query2_ready_o = !(|query2_block);
    end

    always_comb begin
        retire_ready_o = 1'b0;
        retire_addr_o = 32'b0;
        retire_target_bits = ADDR_BASE;
        retire_cacheable_o = 1'b0;
        retire_be_o = 4'b0;
        retire_data_o = 32'b0;
        for (retire_slot = 0; retire_slot < DEPTH;
             retire_slot = retire_slot + 1) begin
            retire_match[retire_slot] = retire_query_valid_i &&
                entries_q[retire_slot].valid &&
                (entries_q[retire_slot].tag == retire_query_tag_i);
            if (retire_match[retire_slot]) begin
                retire_ready_o = retire_ready_o |
                    entries_q[retire_slot].payload_ready;
                retire_addr_o = retire_addr_o | entries_q[retire_slot].addr;
                retire_target_bits = retire_target_bits |
                    entries_q[retire_slot].target;
                retire_cacheable_o = retire_cacheable_o |
                    entries_q[retire_slot].cacheable;
                retire_be_o = retire_be_o | entries_q[retire_slot].be;
                retire_data_o = retire_data_o | entries_q[retire_slot].data;
            end
        end
        retire_target_o = addr_target_e'(retire_target_bits);
    end

    always_ff @(posedge clk) begin
        if (!rstn) begin
            for (state_slot = 0; state_slot < DEPTH;
                 state_slot = state_slot + 1) begin
                entries_q[state_slot] <= '0;
            end
        end else begin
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
                    if (!entries_q[state_slot].base_ready &&
                        base_ready_now[state_slot]) begin
                        entries_q[state_slot].base_ready <= 1'b1;
                        entries_q[state_slot].base_data <=
                            base_data_now[state_slot];
                    end
                    if (!entries_q[state_slot].value_ready &&
                        value_ready_now[state_slot]) begin
                        entries_q[state_slot].value_ready <= 1'b1;
                        entries_q[state_slot].value_data <=
                            value_data_now[state_slot];
                    end
                    if (!entries_q[state_slot].addr_ready &&
                        entries_q[state_slot].base_ready) begin
                        entries_q[state_slot].addr_ready <= 1'b1;
                        entries_q[state_slot].addr <=
                            translated_addr_now[state_slot];
                        entries_q[state_slot].target <= classify_data_target(
                            translated_addr_now[state_slot]
                        );
                        entries_q[state_slot].cacheable <=
                            data_access_cacheable(
                                effective_addr_now[state_slot],
                                translated_addr_now[state_slot],
                                crmd_i,
                                dmw0_i,
                                dmw1_i
                            );
                    end
                    if (!entries_q[state_slot].payload_ready &&
                        entries_q[state_slot].base_ready &&
                        value_ready_now[state_slot]) begin
                        entries_q[state_slot].addr_ready <= 1'b1;
                        entries_q[state_slot].addr <=
                            translated_addr_now[state_slot];
                        entries_q[state_slot].target <= classify_data_target(
                            translated_addr_now[state_slot]
                        );
                        entries_q[state_slot].cacheable <=
                            data_access_cacheable(
                                effective_addr_now[state_slot],
                                translated_addr_now[state_slot],
                                crmd_i,
                                dmw0_i,
                                dmw1_i
                            );
                        entries_q[state_slot].payload_ready <= 1'b1;
                        entries_q[state_slot].be <= make_store_be(
                            entries_q[state_slot].mem,
                            effective_addr_now[state_slot][1:0]
                        );
                        entries_q[state_slot].data <= make_store_data(
                            entries_q[state_slot].mem,
                            effective_addr_now[state_slot][1:0],
                            value_data_now[state_slot]
                        );
                    end
                end
                if (retire_valid_i &&
                    (entries_q[state_slot].tag == retire_tag_i)) begin
                    entries_q[state_slot].valid <= 1'b0;
                end
                if (flush_valid_i && entries_q[state_slot].valid &&
                    (entry_age[state_slot] > flush_age)) begin
                    entries_q[state_slot].valid <= 1'b0;
                end
            end

            if (alloc0_valid_i) begin
                entries_q[alloc0_slot].valid <= 1'b1;
                entries_q[alloc0_slot].tag <= alloc0_tag_i;
                entries_q[alloc0_slot].age <= alloc0_age_i;
                entries_q[alloc0_slot].mem <= alloc0_mem_i;
                entries_q[alloc0_slot].base_ready <= alloc0_base_ready_i;
                entries_q[alloc0_slot].base_tag <= alloc0_base_tag_i;
                entries_q[alloc0_slot].base_data <= alloc0_base_data_i;
                entries_q[alloc0_slot].value_ready <= alloc0_value_ready_i;
                entries_q[alloc0_slot].value_tag <= alloc0_value_tag_i;
                entries_q[alloc0_slot].value_data <= alloc0_value_data_i;
                entries_q[alloc0_slot].imm <= alloc0_imm_i;
                entries_q[alloc0_slot].addr_ready <= 1'b0;
                entries_q[alloc0_slot].addr <= 32'b0;
                entries_q[alloc0_slot].target <= ADDR_BASE;
                entries_q[alloc0_slot].cacheable <= 1'b0;
                entries_q[alloc0_slot].payload_ready <= 1'b0;
                entries_q[alloc0_slot].be <= 4'b0;
                entries_q[alloc0_slot].data <= 32'b0;
            end
            if (alloc1_valid_i) begin
                entries_q[alloc1_target].valid <= 1'b1;
                entries_q[alloc1_target].tag <= alloc1_tag_i;
                entries_q[alloc1_target].age <= alloc1_age_i;
                entries_q[alloc1_target].mem <= alloc1_mem_i;
                entries_q[alloc1_target].base_ready <= alloc1_base_ready_i;
                entries_q[alloc1_target].base_tag <= alloc1_base_tag_i;
                entries_q[alloc1_target].base_data <= alloc1_base_data_i;
                entries_q[alloc1_target].value_ready <= alloc1_value_ready_i;
                entries_q[alloc1_target].value_tag <= alloc1_value_tag_i;
                entries_q[alloc1_target].value_data <= alloc1_value_data_i;
                entries_q[alloc1_target].imm <= alloc1_imm_i;
                entries_q[alloc1_target].addr_ready <= 1'b0;
                entries_q[alloc1_target].addr <= 32'b0;
                entries_q[alloc1_target].target <= ADDR_BASE;
                entries_q[alloc1_target].cacheable <= 1'b0;
                entries_q[alloc1_target].payload_ready <= 1'b0;
                entries_q[alloc1_target].be <= 4'b0;
                entries_q[alloc1_target].data <= 32'b0;
            end
        end
    end
endmodule
