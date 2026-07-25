`timescale 1ns / 1ps

module mul_pipe #(
    parameter integer LATENCY = 4,
    parameter integer TAG_WIDTH = 5
) (
    input  logic        clk,
    input  logic        rstn,
    input  logic        valid_i,
    input  logic [TAG_WIDTH-1:0] rd_i,
    input  logic [31:0] lhs_i,
    input  logic [31:0] rhs_i,
    output logic        ready_o,
    output logic        early_valid_o,
    output logic [TAG_WIDTH-1:0] early_rd_o,
    output logic [31:0] early_result_o,
    output logic        preview_valid_o,
    output logic [TAG_WIDTH-1:0] preview_rd_o,
    output logic [31:0] preview_result_o,
    output logic        valid_o,
    output logic [TAG_WIDTH-1:0] rd_o,
    output logic [31:0] result_o
);
    localparam integer TAIL_STAGES = (LATENCY <= 2) ? 1 : (LATENCY - 2);

    logic                       in_valid_q;
    logic [TAG_WIDTH-1:0]       in_rd_q;
    (* keep = "true", DONT_TOUCH = "yes" *)
    logic [31:0]                in_lhs_q;
    (* keep = "true", DONT_TOUCH = "yes" *)
    logic [31:0]                in_rhs_q;
    logic                       product_valid_q;
    logic [TAG_WIDTH-1:0]       product_rd_q;
    logic [63:0]                product_q;
    logic [TAIL_STAGES-1:0]     v_pipe;
    logic [TAG_WIDTH-1:0]       rd_pipe [TAIL_STAGES-1:0];
    logic [31:0]                res_pipe [TAIL_STAGES-1:0];
    logic [63:0]               product;
    integer i;

    assign ready_o = 1'b1;
    assign product = in_lhs_q * in_rhs_q;
    assign early_valid_o = in_valid_q;
    assign early_rd_o = in_rd_q;
    assign early_result_o = product[31:0];
    assign preview_valid_o = product_valid_q;
    assign preview_rd_o = product_rd_q;
    assign preview_result_o = product_q[31:0];

    always_ff @(posedge clk) begin
        if (!rstn) begin
            in_valid_q <= 1'b0;
            in_rd_q <= '0;
            in_lhs_q <= 32'b0;
            in_rhs_q <= 32'b0;
            product_valid_q <= 1'b0;
            product_rd_q <= '0;
            product_q <= 64'b0;
            v_pipe <= '0;
            for (i = 0; i < TAIL_STAGES; i = i + 1) begin
                rd_pipe[i] <= '0;
                res_pipe[i] <= 32'b0;
            end
        end else begin
            in_valid_q <= valid_i;
            in_rd_q <= rd_i;
            in_lhs_q <= lhs_i;
            in_rhs_q <= rhs_i;
            product_valid_q <= in_valid_q;
            product_rd_q <= in_rd_q;
            product_q <= product;
            v_pipe[0] <= product_valid_q;
            rd_pipe[0] <= product_rd_q;
            res_pipe[0] <= product_q[31:0];
            for (i = 1; i < TAIL_STAGES; i = i + 1) begin
                v_pipe[i] <= v_pipe[i-1];
                rd_pipe[i] <= rd_pipe[i-1];
                res_pipe[i] <= res_pipe[i-1];
            end
        end
    end

    assign valid_o = v_pipe[TAIL_STAGES-1];
    assign rd_o = rd_pipe[TAIL_STAGES-1];
    assign result_o = res_pipe[TAIL_STAGES-1];
endmodule
