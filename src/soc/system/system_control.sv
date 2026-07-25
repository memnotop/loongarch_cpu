`timescale 1ns / 1ps

module system_control #(
    parameter logic [31:0] RESET_CRMD = 32'h0000_0008,
    parameter integer ICACHE_INDEX_BITS = 5,
    parameter integer DCACHE_INDEX_BITS = 14
) (
    input  logic                       clk,
    input  logic                       rstn,
    input  logic                       valid_i,
    input  newcore_types::sys_op_e     op_i,
    input  logic [13:0]                csr_addr_i,
    input  logic [31:0]                src1_i,
    input  logic [31:0]                src2_i,
    input  logic [31:0]                effective_addr_i,
    input  logic [4:0]                 cacop_code_i,
    output logic                       ready_o,
    output logic [31:0]                result_o,
    output logic                       state_change_o,
    output logic                       icache_invalidate_o,
    output logic                       icache_invalidate_all_o,
    output logic                       icache_invalidate_index_o,
    output logic [31:0]                icache_invalidate_addr_o,
    output logic                       dcache_invalidate_o,
    output logic                       dcache_invalidate_all_o,
    output logic                       dcache_invalidate_index_o,
    output logic [31:0]                dcache_invalidate_addr_o,
    output logic [31:0]                crmd_o,
    output logic [31:0]                dmw0_o,
    output logic [31:0]                dmw1_o
);
    import newcore_types::*;

    localparam logic [13:0] CSR_CRMD = 14'h000;
    localparam logic [13:0] CSR_DMW0 = 14'h180;
    localparam logic [13:0] CSR_DMW1 = 14'h181;

    logic [31:0] csr_old_value;
    logic [31:0] csr_write_value;

    localparam logic [31:0] CRMD_WRITE_MASK = 32'h0000_01ff;
    localparam logic [31:0] DMW_WRITE_MASK  = 32'hee00_0039;
    localparam logic [31:0] CPUCFG_ICACHE_GEOMETRY =
        32'h0300_0000 | (ICACHE_INDEX_BITS * 32'h0001_0000);
    localparam logic [31:0] CPUCFG_DCACHE_GEOMETRY =
        32'h0200_0000 | (DCACHE_INDEX_BITS * 32'h0001_0000);

    function automatic logic [31:0] cpucfg_value(input logic [31:0] selector);
        unique case (selector)
            32'd1:    cpucfg_value = 32'h0001_f1f4;
            32'd2:    cpucfg_value = 32'h0000_0000;
            32'd10:   cpucfg_value = 32'h0000_0005;
            32'd11:   cpucfg_value = 32'h0408_0001;
            32'd12:   cpucfg_value = 32'h0408_0001;
            32'd13:   cpucfg_value = 32'h0000_0000;
            32'd16:   cpucfg_value = 32'h0000_0005;
            32'd17:   cpucfg_value = CPUCFG_ICACHE_GEOMETRY;
            32'd18:   cpucfg_value = CPUCFG_DCACHE_GEOMETRY;
            default: cpucfg_value = 32'h0000_0000;
        endcase
    endfunction

    function automatic logic [31:0] writable_csr_value(
        input logic [13:0] address,
        input logic [31:0] value
    );
        unique case (address)
            CSR_CRMD: writable_csr_value = value & CRMD_WRITE_MASK;
            CSR_DMW0,
            CSR_DMW1: writable_csr_value = value & DMW_WRITE_MASK;
            default:  writable_csr_value = 32'b0;
        endcase
    endfunction

    always_comb begin
        unique case (csr_addr_i)
            CSR_CRMD: csr_old_value = crmd_o;
            CSR_DMW0: csr_old_value = dmw0_o;
            CSR_DMW1: csr_old_value = dmw1_o;
            default:  csr_old_value = 32'b0;
        endcase
    end

    assign csr_write_value = writable_csr_value(
        csr_addr_i,
        (op_i == SYS_CSR_XCHG)
            ? ((csr_old_value & ~src1_i) | (src2_i & src1_i))
            : src2_i
    );
    assign ready_o = 1'b1;
    assign result_o = (op_i == SYS_CPUCFG) ? cpucfg_value(src1_i) : csr_old_value;
    always_ff @(posedge clk) begin
        if (!rstn) begin
            crmd_o <= RESET_CRMD;
            dmw0_o <= 32'b0;
            dmw1_o <= 32'b0;
            state_change_o <= 1'b0;
            icache_invalidate_o <= 1'b0;
            icache_invalidate_all_o <= 1'b0;
            icache_invalidate_index_o <= 1'b0;
            icache_invalidate_addr_o <= 32'b0;
            dcache_invalidate_o <= 1'b0;
            dcache_invalidate_all_o <= 1'b0;
            dcache_invalidate_index_o <= 1'b0;
            dcache_invalidate_addr_o <= 32'b0;
        end else begin
            state_change_o <= 1'b0;
            icache_invalidate_o <= 1'b0;
            icache_invalidate_all_o <= 1'b0;
            icache_invalidate_index_o <= 1'b0;
            dcache_invalidate_o <= 1'b0;
            dcache_invalidate_all_o <= 1'b0;
            dcache_invalidate_index_o <= 1'b0;

            if (valid_i) begin
                if ((op_i == SYS_CSR_WR) || (op_i == SYS_CSR_XCHG)) begin
                    unique case (csr_addr_i)
                        CSR_CRMD: crmd_o <= csr_write_value;
                        CSR_DMW0: dmw0_o <= csr_write_value;
                        CSR_DMW1: dmw1_o <= csr_write_value;
                        default: begin
                        end
                    endcase
                    state_change_o <= (csr_addr_i == CSR_CRMD) ||
                                      (csr_addr_i == CSR_DMW0) ||
                                      (csr_addr_i == CSR_DMW1);
                end

                if (op_i == SYS_CACOP) begin
                    icache_invalidate_o <=
                        (cacop_code_i[2:0] == 3'b000) &&
                        (cacop_code_i[4:3] != 2'b11);
                    icache_invalidate_all_o <= 1'b0;
                    icache_invalidate_index_o <=
                        (cacop_code_i[4:3] != 2'b10);
                    icache_invalidate_addr_o <= effective_addr_i;
                    dcache_invalidate_o <=
                        (cacop_code_i[2:0] == 3'b001) &&
                        (cacop_code_i[4:3] != 2'b11);
                    dcache_invalidate_all_o <= 1'b0;
                    dcache_invalidate_index_o <=
                        (cacop_code_i[4:3] != 2'b10);
                    dcache_invalidate_addr_o <= effective_addr_i;
                end
            end
        end
    end
endmodule
