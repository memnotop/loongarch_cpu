`timescale 1ns / 1ps

module memory_lane #(
    parameter integer TAG_WIDTH = 2,
    parameter integer STORE_BUFFER_DEPTH = 4
) (
    input  logic                         clk,
    input  logic                         rstn,

    input  logic                         load_valid_i,
    output logic                         load_ready_o,
    input  logic [TAG_WIDTH-1:0]         load_tag_i,
    input  newcore_types::mem_op_e       load_op_i,
    input  logic [31:0]                  load_addr_i,
    output logic                         load_done_o,
    output logic [TAG_WIDTH-1:0]         load_done_tag_o,
    output logic [31:0]                  load_done_data_o,

    input  logic                         store_valid_i,
    output logic                         store_ready_o,
    input  logic [31:0]                  store_addr_i,
    input  logic [3:0]                   store_be_i,
    input  logic [31:0]                  store_data_i,
    output logic                         store_empty_o,
    output logic                         icache_invalidate_o,
    output logic [31:0]                  icache_invalidate_addr_o,

    output logic                         data_req_valid_o,
    input  logic                         data_req_ready_i,
    output logic                         data_req_write_o,
    output logic [3:0]                   data_req_be_o,
    output logic [31:0]                  data_req_addr_o,
    output logic [31:0]                  data_req_wdata_o,
    input  logic                         data_rsp_valid_i,
    input  logic [31:0]                  data_rsp_rdata_i
);
    import newcore_types::*;

    logic                         load_active_q;
    logic                         load_checked_q;
    logic                         load_sent_q;
    logic [TAG_WIDTH-1:0]         load_tag_q;
    mem_op_e                      load_op_q;
    logic [31:0]                  load_addr_q;
    logic [3:0]                   load_merge_be_q;
    logic [31:0]                  load_merge_data_q;
    logic                         load_fwd_hit_q;
    logic [3:0]                   load_fwd_be_q;
    logic [31:0]                  load_fwd_data_q;

    logic                         sb_push_ready;
    logic                         sb_drain_valid;
    logic                         sb_drain_ready;
    logic [31:0]                  sb_drain_addr;
    logic [1:0]                   sb_drain_target;
    logic [3:0]                   sb_drain_be;
    logic [31:0]                  sb_drain_data;
    logic                         sb_fwd_hit;
    logic [3:0]                   sb_fwd_be;
    logic [31:0]                  sb_fwd_data;
    logic                         sb_full;

    logic [3:0]                   requested_be;
    logic                         full_forward;
    logic                         load_request;
    logic                         load_request_fire;
    logic                         load_forward_done;
    logic                         load_response_done;
    logic [31:0]                  merged_response;
    logic [31:0]                  merge_mask;

    function automatic logic [3:0] load_be(input mem_op_e op, input logic [1:0] offset);
        unique case (op)
            MEM_LD_B, MEM_LD_BU: load_be = 4'b0001 << offset;
            MEM_LD_H, MEM_LD_HU: load_be = offset[1] ? 4'b1100 : 4'b0011;
            default:             load_be = 4'b1111;
        endcase
    endfunction

    function automatic logic [31:0] byte_mask(input logic [3:0] be);
        integer lane;
        begin
            byte_mask = 32'b0;
            for (lane = 0; lane < 4; lane = lane + 1) begin
                if (be[lane]) begin
                    byte_mask[lane*8 +: 8] = 8'hff;
                end
            end
        end
    endfunction

    function automatic logic [31:0] extend_load(
        input mem_op_e op,
        input logic [1:0] offset,
        input logic [31:0] data
    );
        logic [7:0] byte_value;
        logic [15:0] half_value;
        begin
            unique case (offset)
                2'd0: byte_value = data[7:0];
                2'd1: byte_value = data[15:8];
                2'd2: byte_value = data[23:16];
                default: byte_value = data[31:24];
            endcase
            half_value = offset[1] ? data[31:16] : data[15:0];
            unique case (op)
                MEM_LD_B:  extend_load = {{24{byte_value[7]}}, byte_value};
                MEM_LD_BU: extend_load = {24'b0, byte_value};
                MEM_LD_H:  extend_load = {{16{half_value[15]}}, half_value};
                MEM_LD_HU: extend_load = {16'b0, half_value};
                default:   extend_load = data;
            endcase
        end
    endfunction

    store_buffer #(.DEPTH(STORE_BUFFER_DEPTH)) u_store_buffer (
        .clk(clk),
        .rstn(rstn),
        .push_valid_i(store_valid_i),
        .push_ready_o(sb_push_ready),
        .push_addr_i(store_addr_i),
        .push_target_i(classify_data_target(store_addr_i)),
        .push_be_i(store_be_i),
        .push_data_i(store_data_i),
        .drain_ready_i(sb_drain_ready),
        .drain_valid_o(sb_drain_valid),
        .drain_addr_o(sb_drain_addr),
        .drain_target_o(sb_drain_target),
        .drain_be_o(sb_drain_be),
        .drain_data_o(sb_drain_data),
        .fwd_valid_i(load_active_q && !load_checked_q),
        .fwd_addr_i(load_addr_q),
        .fwd_hit_o(sb_fwd_hit),
        .fwd_be_o(sb_fwd_be),
        .fwd_data_o(sb_fwd_data),
        .empty_o(store_empty_o),
        .full_o(sb_full)
    );

    assign load_ready_o = !load_active_q;
    assign store_ready_o = sb_push_ready;
    assign requested_be = load_be(load_op_q, load_addr_q[1:0]);
    assign full_forward = load_active_q && load_checked_q && !load_sent_q && load_fwd_hit_q &&
                          ((load_fwd_be_q & requested_be) == requested_be);
    assign load_request = load_active_q && load_checked_q && !load_sent_q && !full_forward;

    assign data_req_valid_o = load_request || sb_drain_valid;
    assign data_req_write_o = !load_request;
    assign data_req_be_o = load_request ? 4'b1111 : sb_drain_be;
    assign data_req_addr_o = load_request ? load_addr_q : sb_drain_addr;
    assign data_req_wdata_o = load_request ? 32'b0 : sb_drain_data;
    assign load_request_fire = load_request && data_req_ready_i;
    assign sb_drain_ready = !load_request && data_req_ready_i;

    assign load_forward_done = full_forward;
    assign load_response_done = load_active_q && load_sent_q && data_rsp_valid_i;
    assign merge_mask = byte_mask(load_merge_be_q);
    assign merged_response = (data_rsp_rdata_i & ~merge_mask) |
                             (load_merge_data_q & merge_mask);
    assign load_done_o = load_forward_done || load_response_done;
    assign load_done_tag_o = load_tag_q;
    assign load_done_data_o = load_forward_done
        ? extend_load(load_op_q, load_addr_q[1:0], load_fwd_data_q)
        : extend_load(load_op_q, load_addr_q[1:0], merged_response);

    assign icache_invalidate_o = store_valid_i && store_ready_o &&
                                 !store_addr_i[29] && !store_addr_i[22];
    assign icache_invalidate_addr_o = store_addr_i;

    always_ff @(posedge clk) begin
        if (!rstn) begin
            load_active_q <= 1'b0;
            load_checked_q <= 1'b0;
            load_sent_q <= 1'b0;
            load_tag_q <= '0;
            load_op_q <= MEM_NONE;
            load_addr_q <= 32'b0;
            load_merge_be_q <= 4'b0;
            load_merge_data_q <= 32'b0;
            load_fwd_hit_q <= 1'b0;
            load_fwd_be_q <= 4'b0;
            load_fwd_data_q <= 32'b0;
        end else begin
            if (load_valid_i && load_ready_o) begin
                load_active_q <= 1'b1;
                load_checked_q <= 1'b0;
                load_sent_q <= 1'b0;
                load_tag_q <= load_tag_i;
                load_op_q <= load_op_i;
                load_addr_q <= load_addr_i;
                load_merge_be_q <= 4'b0;
                load_merge_data_q <= 32'b0;
                load_fwd_hit_q <= 1'b0;
                load_fwd_be_q <= 4'b0;
                load_fwd_data_q <= 32'b0;
            end
            if (load_active_q && !load_checked_q) begin
                load_checked_q <= 1'b1;
                load_fwd_hit_q <= sb_fwd_hit;
                load_fwd_be_q <= sb_fwd_be;
                load_fwd_data_q <= sb_fwd_data;
            end
            if (load_request_fire) begin
                load_sent_q <= 1'b1;
                load_merge_be_q <= load_fwd_hit_q ? load_fwd_be_q : 4'b0;
                load_merge_data_q <= load_fwd_data_q;
            end
            if (load_done_o) begin
                load_active_q <= 1'b0;
                load_checked_q <= 1'b0;
                load_sent_q <= 1'b0;
            end
        end
    end
endmodule
