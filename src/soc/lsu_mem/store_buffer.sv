`timescale 1ns / 1ps

module store_buffer #(
    parameter integer DEPTH = 4
) (
    input  logic        clk,
    input  logic        rstn,
    input  logic        push_valid_i,
    output logic        push_ready_o,
    input  logic [31:0] push_addr_i,
    input  logic [1:0]  push_target_i,
    input  logic [3:0]  push_be_i,
    input  logic [31:0] push_data_i,
    input  logic        drain_ready_i,
    output logic        drain_valid_o,
    output logic [31:0] drain_addr_o,
    output logic [1:0]  drain_target_o,
    output logic [3:0]  drain_be_o,
    output logic [31:0] drain_data_o,
    input  logic        fwd_valid_i,
    input  logic [31:0] fwd_addr_i,
    output logic        fwd_hit_o,
    output logic [3:0]  fwd_be_o,
    output logic [31:0] fwd_data_o,
    output logic        empty_o,
    output logic        full_o
);
    localparam integer COUNT_W = $clog2(DEPTH + 1);
    localparam integer INDEX_W = (DEPTH <= 2) ? 1 : $clog2(DEPTH);

    logic [31:0] addr_q [DEPTH-1:0];
    logic [1:0]  target_q [DEPTH-1:0];
    logic [3:0]  be_q [DEPTH-1:0];
    logic [31:0] data_q [DEPTH-1:0];
    logic [COUNT_W-1:0] count_q;
    logic [INDEX_W-1:0] oldest_index;
    integer i;
    integer j;
    integer lane;

    assign empty_o = (count_q == '0);
    assign full_o = (count_q == DEPTH[COUNT_W-1:0]);
    assign push_ready_o = !full_o;
    assign drain_valid_o = !empty_o;
    assign oldest_index = count_q[INDEX_W-1:0] - 1'b1;
    assign drain_addr_o = empty_o ? 32'b0 : addr_q[oldest_index];
    assign drain_target_o = empty_o ? 2'b0 : target_q[oldest_index];
    assign drain_be_o = empty_o ? 4'b0 : be_q[oldest_index];
    assign drain_data_o = empty_o ? 32'b0 : data_q[oldest_index];

    wire do_push = push_valid_i && push_ready_o;
    wire do_pop = drain_valid_o && drain_ready_i;

    always_ff @(posedge clk) begin
        if (!rstn) begin
            count_q <= '0;
            for (i = 0; i < DEPTH; i = i + 1) begin
                addr_q[i] <= 32'b0;
                target_q[i] <= 2'b0;
                be_q[i] <= 4'b0;
                data_q[i] <= 32'b0;
            end
        end else begin
            if (do_push) begin
                for (i = DEPTH-1; i > 0; i = i - 1) begin
                    addr_q[i] <= addr_q[i-1];
                    target_q[i] <= target_q[i-1];
                    be_q[i] <= be_q[i-1];
                    data_q[i] <= data_q[i-1];
                end
                addr_q[0] <= push_addr_i;
                target_q[0] <= push_target_i;
                be_q[0] <= push_be_i;
                data_q[0] <= push_data_i;
            end

            unique case ({do_push, do_pop})
                2'b10: count_q <= count_q + 1'b1;
                2'b01: count_q <= count_q - 1'b1;
                default: count_q <= count_q;
            endcase
        end
    end

    always_comb begin
        fwd_hit_o = 1'b0;
        fwd_be_o = 4'b0;
        fwd_data_o = 32'b0;
        for (j = DEPTH - 1; j >= 0; j = j - 1) begin
            if (fwd_valid_i && (j < count_q) &&
                (addr_q[j][31:2] == fwd_addr_i[31:2])) begin
                fwd_hit_o = 1'b1;
                fwd_be_o = fwd_be_o | be_q[j];
                for (lane = 0; lane < 4; lane = lane + 1) begin
                    if (be_q[j][lane]) begin
                        fwd_data_o[lane*8 +: 8] = data_q[j][lane*8 +: 8];
                    end
                end
            end
        end
    end
endmodule
