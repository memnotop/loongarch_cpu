`timescale 1ns / 1ps

module ooo_memory_lane #(
    parameter integer TAG_WIDTH = 5,
    parameter integer STORE_BUFFER_DEPTH = 8
) (
    input  logic                         clk,
    input  logic                         rstn,

    input  logic                         load_valid_i,
    output logic                         load_ready_o,
    input  logic [TAG_WIDTH-1:0]         load_tag_i,
    input  newcore_types::mem_op_e       load_op_i,
    input  logic [31:0]                  load_addr_i,
    input  newcore_types::addr_target_e  load_target_i,
    output logic                         load_done_o,
    output logic [TAG_WIDTH-1:0]         load_done_tag_o,
    output logic [31:0]                  load_done_data_o,

    input  logic                         store_valid_i,
    output logic                         store_ready_o,
    input  logic [31:0]                  store_addr_i,
    input  newcore_types::addr_target_e  store_target_i,
    input  logic [3:0]                   store_be_i,
    input  logic [31:0]                  store_data_i,
    output logic                         store_empty_o,

    output logic                         data_req_valid_o,
    input  logic                         data_req_ready_i,
    output logic                         data_req_write_o,
    output logic [3:0]                   data_req_be_o,
    output logic [31:0]                  data_req_addr_o,
    output logic [1:0]                   data_req_target_o,
    output logic [31:0]                  data_req_wdata_o,
    output logic [TAG_WIDTH-1:0]         data_req_tag_o,
    input  logic                         data_rsp_valid_i,
    input  logic [31:0]                  data_rsp_rdata_i
);
    import newcore_types::*;

    logic                         load_active_q;
    logic                         load_sent_q;
    logic [TAG_WIDTH-1:0]         load_tag_q;
    mem_op_e                      load_op_q;
    logic [31:0]                  load_addr_q;
    addr_target_e                 load_target_q;
    logic [3:0]                   load_merge_be_q;
    logic [31:0]                  load_merge_data_q;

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

    logic                         response_done;
    logic                         load_accept;
    logic                         probe_new_load;
    logic                         probe_valid;
    logic [TAG_WIDTH-1:0]         probe_tag;
    mem_op_e                      probe_op;
    logic [31:0]                  probe_addr;
    addr_target_e                 probe_target;
    logic [3:0]                   probe_requested_be;
    logic                         probe_full_forward;
    logic                         active_forward_done;
    logic                         direct_forward_done;
    logic                         forward_done_q;
    logic [TAG_WIDTH-1:0]         forward_tag_q;
    logic [31:0]                  forward_data_q;
    logic                         load_request;
    logic                         load_request_fire;
    logic [31:0]                  response_mask;
    logic [31:0]                  merged_response;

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

    assign response_done = load_sent_q && data_rsp_valid_i;
    assign load_ready_o = !load_active_q || response_done;
    assign load_accept = load_valid_i && load_ready_o;
    assign probe_new_load = load_accept;
    assign probe_valid = probe_new_load || (load_active_q && !load_sent_q);
    assign probe_tag = load_ready_o ? load_tag_i : load_tag_q;
    assign probe_op = load_ready_o ? load_op_i : load_op_q;
    // A data response is only produced for an accepted outstanding read by
    // the SRAM bus.  Use that protocol fact for the address mux so the
    // load_sent_q state bit does not enter the long forwarding/address path.
    assign probe_addr = (!load_active_q || data_rsp_valid_i)
        ? load_addr_i
        : load_addr_q;
    assign probe_target = load_ready_o ? load_target_i : load_target_q;
    assign probe_requested_be = load_be(probe_op, probe_addr[1:0]);
    assign probe_full_forward = probe_valid && sb_fwd_hit &&
                                ((sb_fwd_be & probe_requested_be) ==
                                 probe_requested_be);
    assign active_forward_done = load_active_q && !load_sent_q &&
                                 !probe_new_load && probe_full_forward;
    assign direct_forward_done = !load_active_q && load_accept &&
                                 probe_full_forward;
    assign load_request = probe_valid && !probe_full_forward;

    store_buffer #(.DEPTH(STORE_BUFFER_DEPTH)) u_store_buffer (
        .clk(clk),
        .rstn(rstn),
        .push_valid_i(store_valid_i),
        .push_ready_o(sb_push_ready),
        .push_addr_i(store_addr_i),
        .push_target_i(store_target_i),
        .push_be_i(store_be_i),
        .push_data_i(store_data_i),
        .drain_ready_i(sb_drain_ready),
        .drain_valid_o(sb_drain_valid),
        .drain_addr_o(sb_drain_addr),
        .drain_target_o(sb_drain_target),
        .drain_be_o(sb_drain_be),
        .drain_data_o(sb_drain_data),
        .fwd_valid_i(1'b1),
        .fwd_addr_i(probe_addr),
        .fwd_hit_o(sb_fwd_hit),
        .fwd_be_o(sb_fwd_be),
        .fwd_data_o(sb_fwd_data),
        .empty_o(store_empty_o),
        .full_o(sb_full)
    );

    assign store_ready_o = sb_push_ready;
    // Forwarding decides whether a probing load still needs the bus, but it
    // never changes the load payload. Select the address/control payload from
    // probe_valid so the store-buffer byte compare is not part of the SRAM
    // address mux. A fully forwarded probe simply holds store drain for this
    // cycle while data_req_valid_o remains low.
    assign data_req_valid_o = load_request ||
                              (sb_drain_valid && !probe_valid);
    assign data_req_write_o = !probe_valid;
    assign data_req_be_o = probe_valid ? 4'b1111 : sb_drain_be;
    assign data_req_addr_o = probe_valid ? probe_addr : sb_drain_addr;
    assign data_req_target_o = probe_valid
        ? probe_target
        : sb_drain_target;
    assign data_req_wdata_o = probe_valid ? 32'b0 : sb_drain_data;
    assign data_req_tag_o = probe_valid ? probe_tag : '0;
    assign load_request_fire = load_request && data_req_ready_i;
    assign sb_drain_ready = !probe_valid && data_req_ready_i;

    assign response_mask = byte_mask(load_merge_be_q);
    assign merged_response = (data_rsp_rdata_i & ~response_mask) |
                             (load_merge_data_q & response_mask);
    assign load_done_o = response_done || forward_done_q;
    assign load_done_tag_o = forward_done_q ? forward_tag_q : load_tag_q;
    assign load_done_data_o = forward_done_q
        ? forward_data_q
        : extend_load(load_op_q, load_addr_q[1:0], merged_response);

    always_ff @(posedge clk) begin
        if (!rstn) begin
            load_active_q <= 1'b0;
            load_sent_q <= 1'b0;
            load_tag_q <= '0;
            load_op_q <= MEM_NONE;
            load_addr_q <= 32'b0;
            load_target_q <= ADDR_BASE;
            load_merge_be_q <= 4'b0;
            load_merge_data_q <= 32'b0;
            forward_done_q <= 1'b0;
            forward_tag_q <= '0;
            forward_data_q <= 32'b0;
        end else begin
            forward_done_q <= 1'b0;
            if (active_forward_done || direct_forward_done) begin
                forward_done_q <= 1'b1;
                forward_tag_q <= probe_tag;
                forward_data_q <= extend_load(
                    probe_op,
                    probe_addr[1:0],
                    sb_fwd_data
                );
            end

            // Keep the merge snapshot current while a load is being probed.
            // Once the request fires, probe_valid drops and the snapshot
            // remains stable until the memory response arrives.
            if (probe_valid) begin
                load_merge_be_q <= sb_fwd_hit ? sb_fwd_be : 4'b0;
                load_merge_data_q <= sb_fwd_data;
            end

            if (response_done) begin
                if (load_accept) begin
                    load_active_q <= 1'b1;
                    load_sent_q <= load_request_fire;
                    load_tag_q <= load_tag_i;
                    load_op_q <= load_op_i;
                    load_addr_q <= load_addr_i;
                    load_target_q <= load_target_i;
                end else begin
                    load_active_q <= 1'b0;
                    load_sent_q <= 1'b0;
                end
            end else if (active_forward_done) begin
                load_active_q <= 1'b0;
                load_sent_q <= 1'b0;
            end else if (!load_active_q && load_accept) begin
                if (direct_forward_done) begin
                    load_active_q <= 1'b0;
                    load_sent_q <= 1'b0;
                end else begin
                    load_active_q <= 1'b1;
                    load_sent_q <= load_request_fire;
                    load_tag_q <= load_tag_i;
                    load_op_q <= load_op_i;
                    load_addr_q <= load_addr_i;
                    load_target_q <= load_target_i;
                end
            end else if (load_active_q && !load_sent_q && load_request_fire) begin
                load_sent_q <= 1'b1;
            end
        end
    end
endmodule
