`timescale 1ns / 1ps

package newcore_types;
    typedef enum logic [3:0] {
        OP_NOP    = 4'd0,
        OP_ALU    = 4'd1,
        OP_LOAD   = 4'd2,
        OP_STORE  = 4'd3,
        OP_BRANCH = 4'd4,
        OP_JUMP   = 4'd5,
        OP_MUL    = 4'd6,
        OP_SYSTEM = 4'd7
    } op_kind_e;

    typedef enum logic [4:0] {
        ALU_ADD   = 5'd0,
        ALU_SUB   = 5'd1,
        ALU_AND   = 5'd2,
        ALU_OR    = 5'd3,
        ALU_XOR   = 5'd4,
        ALU_NOR   = 5'd5,
        ALU_SLT   = 5'd6,
        ALU_SLTU  = 5'd7,
        ALU_SLL   = 5'd8,
        ALU_SRL   = 5'd9,
        ALU_SRA   = 5'd10,
        ALU_LUI   = 5'd11,
        ALU_PASS  = 5'd12
    } alu_op_e;

    typedef enum logic [3:0] {
        BR_NONE   = 4'd0,
        BR_EQ     = 4'd1,
        BR_NE     = 4'd2,
        BR_LT     = 4'd3,
        BR_GE     = 4'd4,
        BR_LTU    = 4'd5,
        BR_GEU    = 4'd6,
        BR_ALWAYS = 4'd7,
        BR_JIRL   = 4'd8
    } br_op_e;

    typedef enum logic [3:0] {
        MEM_NONE = 4'd0,
        MEM_LD_B = 4'd1,
        MEM_LD_H = 4'd2,
        MEM_LD_W = 4'd3,
        MEM_LD_BU = 4'd4,
        MEM_LD_HU = 4'd5,
        MEM_ST_B = 4'd6,
        MEM_ST_H = 4'd7,
        MEM_ST_W = 4'd8
    } mem_op_e;

    typedef enum logic [3:0] {
        SYS_NONE     = 4'd0,
        SYS_CSR_RD   = 4'd1,
        SYS_CSR_WR   = 4'd2,
        SYS_CSR_XCHG = 4'd3,
        SYS_CPUCFG   = 4'd4,
        SYS_CACOP    = 4'd5,
        SYS_TLB_NOP  = 4'd6,
        SYS_ERTN     = 4'd7
    } sys_op_e;

    typedef enum logic [1:0] {
        ADDR_BASE = 2'd0,
        ADDR_EXT  = 2'd1,
        ADDR_UART = 2'd2
    } addr_target_e;

    typedef struct packed {
        logic         valid;
        logic [31:0]  physical;
        addr_target_e target;
        logic         cacheable;
        logic         mmio;
    } addr_attr_t;

    function automatic logic dmw_enabled_for_plv(
        input logic [31:0] dmw,
        input logic [1:0]  plv
    );
        unique case (plv)
            2'd0:    dmw_enabled_for_plv = dmw[0];
            2'd3:    dmw_enabled_for_plv = dmw[3];
            default: dmw_enabled_for_plv = 1'b0;
        endcase
    endfunction

    function automatic logic dmw_matches(
        input logic [31:0] virtual_address,
        input logic [31:0] crmd,
        input logic [31:0] dmw
    );
        dmw_matches = !crmd[3] && crmd[4] &&
                      dmw_enabled_for_plv(dmw, crmd[1:0]) &&
                      (virtual_address[31:29] == dmw[31:29]);
    endfunction

    function automatic logic [31:0] translate_virtual_address(
        input logic [31:0] virtual_address,
        input logic [31:0] crmd,
        input logic [31:0] dmw0,
        input logic [31:0] dmw1
    );
        if (dmw_matches(virtual_address, crmd, dmw0)) begin
            translate_virtual_address = {dmw0[27:25], virtual_address[28:0]};
        end else if (dmw_matches(virtual_address, crmd, dmw1)) begin
            translate_virtual_address = {dmw1[27:25], virtual_address[28:0]};
        end else begin
            translate_virtual_address = virtual_address;
        end
    endfunction

    function automatic logic is_uart_mmio_address(
        input logic [31:0] physical_address
    );
        is_uart_mmio_address =
            (physical_address[31:12] == 20'h1f000) ||
            (physical_address[31:24] == 8'hbf);
    endfunction

    function automatic addr_target_e classify_data_target(
        input logic [31:0] physical_address
    );
        if (is_uart_mmio_address(physical_address) ||
            physical_address[29]) begin
            classify_data_target = ADDR_UART;
        end else if (physical_address[22]) begin
            classify_data_target = ADDR_EXT;
        end else begin
            classify_data_target = ADDR_BASE;
        end
    endfunction

    function automatic logic data_access_cacheable(
        input logic [31:0] virtual_address,
        input logic [31:0] physical_address,
        input logic [31:0] crmd,
        input logic [31:0] dmw0,
        input logic [31:0] dmw1
    );
        logic [1:0] mat;
        begin
            mat = crmd[8:7];
            if (dmw_matches(virtual_address, crmd, dmw0)) begin
                mat = dmw0[5:4];
            end else if (dmw_matches(virtual_address, crmd, dmw1)) begin
                mat = dmw1[5:4];
            end else if (!crmd[3] && crmd[4]) begin
                mat = 2'b00;
            end
            data_access_cacheable = (mat == 2'b01) &&
                !is_uart_mmio_address(physical_address) &&
                !physical_address[29];
        end
    endfunction

    typedef struct packed {
        logic        valid;
        logic        illegal;
        logic [31:0] pc;
        logic [31:0] inst;
        op_kind_e    kind;
        alu_op_e     alu;
        br_op_e      br;
        mem_op_e     mem;
        sys_op_e     sys;
        logic [4:0]  rd;
        logic [4:0]  rj;
        logic [4:0]  rk;
        logic        rd_we;
        logic        use_rj;
        logic        use_rk;
        logic        use_pc;
        logic [31:0] imm;
        logic [13:0] csr_addr;
        logic [4:0]  cacop_code;
        logic        serializing;
        logic        predicted_taken;
        logic [31:0] predicted_target;
        logic [5:0]  predicted_history;
    } uop_t;

    typedef struct packed {
        logic        valid;
        logic        write;
        logic [3:0]  be;
        logic [31:0] addr;
        logic [31:0] wdata;
    } mem_req_t;

    typedef struct packed {
        logic        valid;
        logic [31:0] rdata;
    } mem_rsp_t;

    typedef struct packed {
        logic        valid;
        logic        rd_we;
        logic [4:0]  rd;
        logic [31:0] data;
        logic [31:0] pc;
        logic        is_branch;
        logic        branch_taken;
        logic [31:0] branch_target;
        logic        predicted_taken;
        logic [31:0] predicted_target;
    } wb_t;

    typedef struct packed {
        logic        valid;
        logic [31:0] pc;
        logic [31:0] inst;
        logic        predicted_taken;
        logic [31:0] predicted_target;
        logic [5:0]  predicted_history;
    } fetch_pkt_t;
endpackage
