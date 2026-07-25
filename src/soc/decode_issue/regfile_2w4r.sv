`timescale 1ns / 1ps

module regfile_2w4r (
    input  logic        clk,
    input  logic        rstn,
    input  logic [4:0]  raddr0_i,
    input  logic [4:0]  raddr1_i,
    input  logic [4:0]  raddr2_i,
    input  logic [4:0]  raddr3_i,
    output logic [31:0] rdata0_o,
    output logic [31:0] rdata1_o,
    output logic [31:0] rdata2_o,
    output logic [31:0] rdata3_o,
    input  logic        we0_i,
    input  logic [4:0]  waddr0_i,
    input  logic [31:0] wdata0_i,
    input  logic        we1_i,
    input  logic [4:0]  waddr1_i,
    input  logic [31:0] wdata1_i
);
    logic [31:0] regs [31:0];
    integer i;

    always_ff @(posedge clk) begin
        if (!rstn) begin
            for (i = 0; i < 32; i = i + 1) begin
                regs[i] <= 32'b0;
            end
        end else begin
            if (we0_i && (waddr0_i != 5'd0)) begin
                regs[waddr0_i] <= wdata0_i;
            end
            if (we1_i && (waddr1_i != 5'd0) && !(we0_i && (waddr0_i == waddr1_i))) begin
                regs[waddr1_i] <= wdata1_i;
            end
        end
    end

    function automatic logic [31:0] read_reg(input logic [4:0] addr);
        logic [31:0] value;
        begin
            if (addr == 5'd0) begin
                value = 32'b0;
            end else if (we0_i && (waddr0_i == addr)) begin
                value = wdata0_i;
            end else if (we1_i && (waddr1_i == addr)) begin
                value = wdata1_i;
            end else begin
                value = regs[addr];
            end
            read_reg = value;
        end
    endfunction

    always_comb begin
        rdata0_o = read_reg(raddr0_i);
        rdata1_o = read_reg(raddr1_i);
        rdata2_o = read_reg(raddr2_i);
        rdata3_o = read_reg(raddr3_i);
    end
endmodule
