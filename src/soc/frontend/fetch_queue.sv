`timescale 1ns / 1ps

module fetch_queue #(
    parameter integer DEPTH = 4
) (
    input  logic                 clk,
    input  logic                 rstn,
    input  logic                 flush_i,
    input  logic [31:0]          flush_pc_i,
    input  logic                 update_valid_i,
    input  logic [31:0]          update_pc_i,
    input  logic                 update_taken_i,
    input  logic [31:0]          update_target_i,
    output logic                 imem_req_valid_o,
    input  logic                 imem_req_ready_i,
    output logic [31:0]          imem_req_addr_o,
    input  logic                 imem_rsp_valid_i,
    input  logic [63:0]          imem_rsp_data_i,
    output newcore_types::fetch_pkt_t slot0_o,
    output newcore_types::fetch_pkt_t slot1_o,
    input  logic                 pop0_i,
    input  logic                 pop1_i
);
    import newcore_types::*;

    localparam integer PTR_W = (DEPTH <= 2) ? 1 : $clog2(DEPTH);
    fetch_pkt_t fifo_q [DEPTH-1:0];
    logic [PTR_W-1:0] head_q;
    logic [PTR_W-1:0] tail_q;
    logic [PTR_W:0] count_q;
    logic [31:0] next_pc_q;
    logic        waiting_q;
    logic [31:0] req_pc_q;
    logic        pred_taken;
    logic [31:0] pred_target;
    integer i;

    btb_bht u_predictor (
        .clk(clk),
        .rstn(rstn),
        .pc_i(next_pc_q),
        .predict_taken_o(pred_taken),
        .predict_target_o(pred_target),
        .update_valid_i(update_valid_i),
        .update_pc_i(update_pc_i),
        .update_taken_i(update_taken_i),
        .update_target_i(update_target_i)
    );

    function automatic [PTR_W-1:0] inc_ptr(input [PTR_W-1:0] ptr);
        if (ptr == DEPTH-1) begin
            inc_ptr = '0;
        end else begin
            inc_ptr = ptr + {{(PTR_W-1){1'b0}}, 1'b1};
        end
    endfunction

    function automatic [PTR_W-1:0] add_ptr(input [PTR_W-1:0] ptr, input integer add);
        integer tmp;
        begin
            tmp = ptr + add;
            while (tmp >= DEPTH) begin
                tmp = tmp - DEPTH;
            end
            add_ptr = tmp[PTR_W-1:0];
        end
    endfunction

    assign imem_req_valid_o = !waiting_q && (count_q <= (DEPTH-2));
    assign imem_req_addr_o = {next_pc_q[31:3], 3'b0};
    assign slot0_o = (count_q != 0) ? fifo_q[head_q] : '0;
    assign slot1_o = (count_q > 1) ? fifo_q[inc_ptr(head_q)] : '0;

    wire [1:0] pop_count = {1'b0, pop0_i && (count_q != 0)} +
                           {1'b0, pop1_i && (count_q > 1)};

    always_ff @(posedge clk) begin
        if (!rstn) begin
            head_q <= '0;
            tail_q <= '0;
            count_q <= '0;
            next_pc_q <= 32'h8000_0000;
            waiting_q <= 1'b0;
            req_pc_q <= 32'b0;
            for (i = 0; i < DEPTH; i = i + 1) begin
                fifo_q[i] <= '0;
            end
        end else if (flush_i) begin
            head_q <= '0;
            tail_q <= '0;
            count_q <= '0;
            next_pc_q <= flush_pc_i;
            waiting_q <= 1'b0;
        end else begin
            if (pop_count != 0) begin
                head_q <= add_ptr(head_q, pop_count);
                count_q <= count_q - pop_count;
            end

            if (imem_req_valid_o && imem_req_ready_i) begin
                waiting_q <= 1'b1;
                req_pc_q <= imem_req_addr_o;
                next_pc_q <= pred_taken ? pred_target : (next_pc_q + 32'd8);
            end

            if (imem_rsp_valid_i && waiting_q) begin
                fifo_q[tail_q].valid <= 1'b1;
                fifo_q[tail_q].pc <= req_pc_q;
                fifo_q[tail_q].inst <= imem_rsp_data_i[31:0];
                fifo_q[tail_q].predicted_taken <= 1'b0;
                fifo_q[tail_q].predicted_target <= req_pc_q + 32'd4;

                fifo_q[inc_ptr(tail_q)].valid <= 1'b1;
                fifo_q[inc_ptr(tail_q)].pc <= req_pc_q + 32'd4;
                fifo_q[inc_ptr(tail_q)].inst <= imem_rsp_data_i[63:32];
                fifo_q[inc_ptr(tail_q)].predicted_taken <= pred_taken;
                fifo_q[inc_ptr(tail_q)].predicted_target <= pred_target;

                tail_q <= add_ptr(tail_q, 2);
                count_q <= count_q + 2;
                waiting_q <= 1'b0;
            end
        end
    end
endmodule
