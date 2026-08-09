`timescale 1ns / 1ps

module thinpad_top #(
    parameter SIM_MODE = 0,
    parameter USE_COMPACT_OOO = 1,
    parameter integer CPU_CLK_HZ = 83_974_359,
    parameter integer UART_BAUD = 115_200,
    parameter integer BASE_SRAM_READ_WAIT = 1,
    parameter integer EXT_SRAM_READ_WAIT = 1,
    parameter logic [31:0] CPU_RESET_PC = 32'h1c00_0000
) (
    input  wire        clk,
    input  wire        reset_btn,
    inout  wire [31:0] base_ram_data,
    output wire [19:0] base_ram_addr,
    output wire [3:0]  base_ram_be_n,
    output wire        base_ram_ce_n,
    output wire        base_ram_oe_n,
    output wire        base_ram_we_n,
    inout  wire [31:0] ext_ram_data,
    output wire [19:0] ext_ram_addr,
    output wire [3:0]  ext_ram_be_n,
    output wire        ext_ram_ce_n,
    output wire        ext_ram_oe_n,
    output wire        ext_ram_we_n,
    output wire        TXD,
    input  wire        RXD
);
    wire cpu_clk;
    wire pll_locked;
    wire resetn;
    reg [1:0] rst_sync;

    generate
        if (SIM_MODE == 1) begin : gen_sim_clock
            assign cpu_clk = clk;
            assign pll_locked = reset_btn;
            assign resetn = reset_btn;
        end else begin : gen_board_clock
            clk_wiz_0 u_clk (
                .clk_in1(clk),
                .mycpu_clk(cpu_clk),
                .reset(reset_btn),
                .locked(pll_locked)
            );
            always @(posedge cpu_clk or negedge pll_locked) begin
                if (!pll_locked) begin
                    rst_sync <= 2'b00;
                end else begin
                    rst_sync <= {rst_sync[0], 1'b1};
                end
            end
            assign resetn = rst_sync[1];
        end
    endgenerate

    wire [31:0] base_ram_rdata;
    wire [31:0] base_ram_wdata;
    wire [31:0] ext_ram_rdata;
    wire [31:0] ext_ram_wdata;
    wire        ext_ram_we_n_bus;
    (* MAX_FANOUT = 4 *) wire ext_ram_write_start;
    (* IOB = "TRUE", KEEP = "TRUE" *) reg [31:0] ext_ram_t_q;
    (* IOB = "TRUE", KEEP = "TRUE" *) reg ext_ram_we_n_q;

    assign base_ram_data = base_ram_we_n ? 32'hzzzz_zzzz : base_ram_wdata;
    assign base_ram_rdata = base_ram_data;
    assign ext_ram_rdata = ext_ram_data;
    assign ext_ram_we_n = ext_ram_we_n_q;

    always @(posedge cpu_clk) begin
        if (!resetn) begin
            ext_ram_t_q <= {32{1'b1}};
            ext_ram_we_n_q <= 1'b1;
        end else begin
            // The accepted write pulse and payload are sampled on the same
            // edge that enters EXT_DWRITE. The next edge releases all bits,
            // preserving the original one-cycle write protocol.
            ext_ram_t_q <= {32{!ext_ram_write_start}};
            ext_ram_we_n_q <= !ext_ram_write_start;
        end
    end

    genvar ext_data_bit;
    generate
        for (ext_data_bit = 0; ext_data_bit < 32; ext_data_bit = ext_data_bit + 1) begin : gen_ext_data_iob
            assign ext_ram_data[ext_data_bit] = ext_ram_t_q[ext_data_bit]
                ? 1'bz
                : ext_ram_wdata[ext_data_bit];
        end
    endgenerate

    wire        inst_req_valid;
    wire        inst_req_ready;
    wire [31:0] inst_req_addr;
    wire        inst_rsp_valid;
    wire [63:0] inst_rsp_data;
    wire        data_req_valid;
    wire        data_req_ready;
    wire        data_req_write;
    wire [3:0]  data_req_be;
    wire [31:0] data_req_addr;
    wire [1:0]  data_req_target;
    wire [31:0] data_req_wdata;
    wire [4:0]  data_req_tag;
    wire        data_rsp_valid;
    wire [31:0] data_rsp_rdata;
    wire        ext_early_read_valid;
    wire [31:0] ext_early_read_addr;
    wire [4:0]  ext_early_read_tag;

    generate
        if (USE_COMPACT_OOO != 0) begin : gen_r2_cpu
            compact_ooo_cpu #(
                .RESET_PC(CPU_RESET_PC)
            ) u_cpu (
                .clk(cpu_clk),
                .rstn(resetn),
                .inst_req_valid_o(inst_req_valid),
                .inst_req_ready_i(inst_req_ready),
                .inst_req_addr_o(inst_req_addr),
                .inst_rsp_valid_i(inst_rsp_valid),
                .inst_rsp_data_i(inst_rsp_data),
                .data_req_valid_o(data_req_valid),
                .data_req_ready_i(data_req_ready),
                .data_req_write_o(data_req_write),
                .data_req_be_o(data_req_be),
                .data_req_addr_o(data_req_addr),
                .data_req_target_o(data_req_target),
                .data_req_wdata_o(data_req_wdata),
                .data_req_tag_o(data_req_tag),
                .data_rsp_valid_i(data_rsp_valid),
                .data_rsp_rdata_i(data_rsp_rdata),
                .ext_early_read_valid_o(ext_early_read_valid),
                .ext_early_read_addr_o(ext_early_read_addr),
                .ext_early_read_tag_o(ext_early_read_tag),
                .trace0_valid_o(),
                .trace0_rd_o(),
                .trace0_data_o(),
                .trace1_valid_o(),
                .trace1_rd_o(),
                .trace1_data_o(),
                .branch_debug_valid_o(),
                .branch_debug_pc_o(),
                .branch_debug_lhs_o(),
                .branch_debug_rhs_o(),
                .branch_debug_taken_o()
            );
        end else begin : gen_r1_cpu
            micro_window_cpu u_cpu (
                .clk(cpu_clk),
                .rstn(resetn),
                .inst_req_valid_o(inst_req_valid),
                .inst_req_ready_i(inst_req_ready),
                .inst_req_addr_o(inst_req_addr),
                .inst_rsp_valid_i(inst_rsp_valid),
                .inst_rsp_data_i(inst_rsp_data),
                .data_req_valid_o(data_req_valid),
                .data_req_ready_i(data_req_ready),
                .data_req_write_o(data_req_write),
                .data_req_be_o(data_req_be),
                .data_req_addr_o(data_req_addr),
                .data_req_target_o(data_req_target),
                .data_req_wdata_o(data_req_wdata),
                .data_rsp_valid_i(data_rsp_valid),
                .data_rsp_rdata_i(data_rsp_rdata),
                .trace_valid_o(),
                .trace_rd_o(),
                .trace_data_o()
            );
            assign ext_early_read_valid = 1'b0;
            assign ext_early_read_addr = 32'b0;
            assign data_req_tag = 5'b0;
            assign ext_early_read_tag = 5'b0;
        end
    endgenerate

    dual_bank_sram_bus #(
        .CLK_HZ(CPU_CLK_HZ),
        .UART_BAUD(UART_BAUD),
        .BASE_SRAM_READ_WAIT(BASE_SRAM_READ_WAIT),
        .EXT_SRAM_READ_WAIT(EXT_SRAM_READ_WAIT)
    ) u_bus (
        .clk(cpu_clk),
        .rstn(resetn),
        .inst_req_valid_i(inst_req_valid),
        .inst_req_ready_o(inst_req_ready),
        .inst_req_addr_i(inst_req_addr),
        .inst_rsp_valid_o(inst_rsp_valid),
        .inst_rsp_data_o(inst_rsp_data),
        .data_req_valid_i(data_req_valid),
        .data_req_ready_o(data_req_ready),
        .data_req_write_i(data_req_write),
        .data_req_be_i(data_req_be),
        .data_req_addr_i(data_req_addr),
        .data_req_target_i(data_req_target),
        .data_req_wdata_i(data_req_wdata),
        .data_req_tag_i(data_req_tag),
        .data_rsp_valid_o(data_rsp_valid),
        .data_rsp_rdata_o(data_rsp_rdata),
        .ext_early_read_valid_i(ext_early_read_valid),
        .ext_early_read_addr_i(ext_early_read_addr),
        .ext_early_read_tag_i(ext_early_read_tag),
        .base_ram_addr_o(base_ram_addr),
        .base_ram_wdata_o(base_ram_wdata),
        .base_ram_be_n_o(base_ram_be_n),
        .base_ram_ce_n_o(base_ram_ce_n),
        .base_ram_oe_n_o(base_ram_oe_n),
        .base_ram_we_n_o(base_ram_we_n),
        .base_ram_rdata_i(base_ram_rdata),
        .ext_ram_addr_o(ext_ram_addr),
        .ext_ram_wdata_o(ext_ram_wdata),
        .ext_ram_be_n_o(ext_ram_be_n),
        .ext_ram_ce_n_o(ext_ram_ce_n),
        .ext_ram_oe_n_o(ext_ram_oe_n),
        .ext_ram_we_n_o(ext_ram_we_n_bus),
        .ext_ram_write_start_o(ext_ram_write_start),
        .ext_ram_rdata_i(ext_ram_rdata),
        .rxd_i(RXD),
        .txd_o(TXD)
    );
endmodule
