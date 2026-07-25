`timescale 1ns / 1ps

module line_buffer (
    input  logic        clk,
    input  logic        rstn,
    input  logic        flush_i,
    input  logic        fill_valid_i,
    input  logic [31:0] fill_addr_i,
    input  logic [31:0] fill_data_i,
    input  logic        lookup_valid_i,
    input  logic [31:0] lookup_addr_i,
    output logic        lookup_hit_o,
    output logic [31:0] lookup_data_o
);
    logic        valid_q;
    logic [29:0] tag_q;
    logic [31:0] data_q;

    always_ff @(posedge clk) begin
        if (!rstn || flush_i) begin
            valid_q <= 1'b0;
            tag_q <= 30'b0;
            data_q <= 32'b0;
        end else if (fill_valid_i) begin
            valid_q <= 1'b1;
            tag_q <= fill_addr_i[31:2];
            data_q <= fill_data_i;
        end
    end

    assign lookup_hit_o = lookup_valid_i && valid_q && (tag_q == lookup_addr_i[31:2]);
    assign lookup_data_o = data_q;
endmodule
