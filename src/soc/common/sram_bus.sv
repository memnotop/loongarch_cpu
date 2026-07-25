`timescale 1ns / 1ps

module sram_bus #(
    parameter integer CLK_HZ = 160_000_000,
    parameter integer SRAM_READ_WAIT = 3
) (
    input  logic        clk,
    input  logic        rstn,

    input  logic        inst_req_valid_i,
    output logic        inst_req_ready_o,
    input  logic [31:0] inst_req_addr_i,
    output logic        inst_rsp_valid_o,
    output logic [63:0] inst_rsp_data_o,

    input  logic        data_req_valid_i,
    output logic        data_req_ready_o,
    input  logic        data_req_write_i,
    input  logic [3:0]  data_req_be_i,
    input  logic [31:0] data_req_addr_i,
    input  logic [31:0] data_req_wdata_i,
    output logic        data_rsp_valid_o,
    output logic [31:0] data_rsp_rdata_o,

    output logic [19:0] base_ram_addr_o,
    output logic [31:0] base_ram_wdata_o,
    output logic [3:0]  base_ram_be_n_o,
    output logic        base_ram_ce_n_o,
    output logic        base_ram_oe_n_o,
    output logic        base_ram_we_n_o,
    input  logic [31:0] base_ram_rdata_i,

    output logic [19:0] ext_ram_addr_o,
    output logic [31:0] ext_ram_wdata_o,
    output logic [3:0]  ext_ram_be_n_o,
    output logic        ext_ram_ce_n_o,
    output logic        ext_ram_oe_n_o,
    output logic        ext_ram_we_n_o,
    input  logic [31:0] ext_ram_rdata_i,

    input  logic        rxd_i,
    output logic        txd_o
);
    typedef enum logic [3:0] {
        S_IDLE,
        S_DREAD_WAIT,
        S_DWRITE_WAIT,
        S_IREAD_LOW,
        S_IREAD_HIGH,
        S_UART_WAIT
    } state_e;

    state_e state_q;
    logic [2:0] wait_q;
    logic       req_ext_q;
    logic [31:0] req_addr_q;
    logic [31:0] req_wdata_q;
    logic [3:0]  req_be_q;
    logic [31:0] inst_addr_q;
    logic [31:0] inst_low_q;
    logic        uart_req_valid;
    logic        uart_req_ready;
    logic        uart_rsp_valid;
    logic [31:0] uart_rsp_rdata;

    wire data_is_uart = data_req_addr_i[29];
    wire data_is_ext = data_req_addr_i[22] && !data_is_uart;
    wire data_fire = data_req_valid_i && data_req_ready_o;
    wire inst_fire = inst_req_valid_i && inst_req_ready_o;
    wire read_done = (wait_q == 3'b0);

    assign data_req_ready_o = (state_q == S_IDLE) && (!data_is_uart || uart_req_ready);
    assign inst_req_ready_o = (state_q == S_IDLE) && !data_req_valid_i;
    assign uart_req_valid = (state_q == S_IDLE) && data_req_valid_i && data_is_uart;

    uart_mmio #(
        .CLK_HZ(CLK_HZ),
        .BAUD(9600)
    ) u_uart (
        .clk(clk),
        .rstn(rstn),
        .req_valid_i(uart_req_valid),
        .req_ready_o(uart_req_ready),
        .req_write_i(data_req_write_i),
        .req_addr_i(data_req_addr_i[2:0]),
        .req_wdata_i(data_req_wdata_i),
        .rsp_valid_o(uart_rsp_valid),
        .rsp_rdata_o(uart_rsp_rdata),
        .rxd_i(rxd_i),
        .txd_o(txd_o)
    );

    always_comb begin
        base_ram_addr_o = 20'b0;
        base_ram_wdata_o = 32'b0;
        base_ram_be_n_o = 4'b1111;
        base_ram_ce_n_o = 1'b1;
        base_ram_oe_n_o = 1'b1;
        base_ram_we_n_o = 1'b1;
        ext_ram_addr_o = 20'b0;
        ext_ram_wdata_o = 32'b0;
        ext_ram_be_n_o = 4'b1111;
        ext_ram_ce_n_o = 1'b1;
        ext_ram_oe_n_o = 1'b1;
        ext_ram_we_n_o = 1'b1;

        unique case (state_q)
            S_DREAD_WAIT: begin
                if (req_ext_q) begin
                    ext_ram_addr_o = req_addr_q[21:2];
                    ext_ram_ce_n_o = 1'b0;
                    ext_ram_oe_n_o = 1'b0;
                    ext_ram_be_n_o = 4'b0000;
                end else begin
                    base_ram_addr_o = req_addr_q[21:2];
                    base_ram_ce_n_o = 1'b0;
                    base_ram_oe_n_o = 1'b0;
                    base_ram_be_n_o = 4'b0000;
                end
            end
            S_DWRITE_WAIT: begin
                if (req_ext_q) begin
                    ext_ram_addr_o = req_addr_q[21:2];
                    ext_ram_wdata_o = req_wdata_q;
                    ext_ram_ce_n_o = 1'b0;
                    ext_ram_we_n_o = 1'b0;
                    ext_ram_be_n_o = ~req_be_q;
                end else begin
                    base_ram_addr_o = req_addr_q[21:2];
                    base_ram_wdata_o = req_wdata_q;
                    base_ram_ce_n_o = 1'b0;
                    base_ram_we_n_o = 1'b0;
                    base_ram_be_n_o = ~req_be_q;
                end
            end
            S_IREAD_LOW, S_IREAD_HIGH: begin
                base_ram_addr_o = (state_q == S_IREAD_LOW) ? inst_addr_q[21:2] : (inst_addr_q[21:2] + 20'd1);
                base_ram_ce_n_o = 1'b0;
                base_ram_oe_n_o = 1'b0;
                base_ram_be_n_o = 4'b0000;
            end
            default: begin
            end
        endcase
    end

    always_ff @(posedge clk) begin
        if (!rstn) begin
            state_q <= S_IDLE;
            wait_q <= 3'b0;
            req_ext_q <= 1'b0;
            req_addr_q <= 32'b0;
            req_wdata_q <= 32'b0;
            req_be_q <= 4'b0;
            inst_addr_q <= 32'b0;
            inst_low_q <= 32'b0;
            inst_rsp_valid_o <= 1'b0;
            inst_rsp_data_o <= 64'b0;
            data_rsp_valid_o <= 1'b0;
            data_rsp_rdata_o <= 32'b0;
        end else begin
            inst_rsp_valid_o <= 1'b0;
            data_rsp_valid_o <= 1'b0;

            unique case (state_q)
                S_IDLE: begin
                    wait_q <= SRAM_READ_WAIT[2:0];
                    if (data_fire && data_is_uart) begin
                        state_q <= S_UART_WAIT;
                    end else if (data_fire) begin
                        req_ext_q <= data_is_ext;
                        req_addr_q <= data_req_addr_i;
                        req_wdata_q <= data_req_wdata_i;
                        req_be_q <= data_req_be_i;
                        state_q <= data_req_write_i ? S_DWRITE_WAIT : S_DREAD_WAIT;
                    end else if (inst_fire) begin
                        inst_addr_q <= {inst_req_addr_i[31:3], 3'b0};
                        state_q <= S_IREAD_LOW;
                    end
                end
                S_DREAD_WAIT: begin
                    if (read_done) begin
                        data_rsp_valid_o <= 1'b1;
                        data_rsp_rdata_o <= req_ext_q ? ext_ram_rdata_i : base_ram_rdata_i;
                        state_q <= S_IDLE;
                    end else begin
                        wait_q <= wait_q - 1'b1;
                    end
                end
                S_DWRITE_WAIT: begin
                    data_rsp_valid_o <= 1'b1;
                    data_rsp_rdata_o <= 32'b0;
                    state_q <= S_IDLE;
                end
                S_IREAD_LOW: begin
                    if (read_done) begin
                        inst_low_q <= base_ram_rdata_i;
                        wait_q <= SRAM_READ_WAIT[2:0];
                        state_q <= S_IREAD_HIGH;
                    end else begin
                        wait_q <= wait_q - 1'b1;
                    end
                end
                S_IREAD_HIGH: begin
                    if (read_done) begin
                        inst_rsp_valid_o <= 1'b1;
                        inst_rsp_data_o <= {base_ram_rdata_i, inst_low_q};
                        state_q <= S_IDLE;
                    end else begin
                        wait_q <= wait_q - 1'b1;
                    end
                end
                default: begin
                    if (uart_rsp_valid) begin
                        data_rsp_valid_o <= 1'b1;
                        data_rsp_rdata_o <= uart_rsp_rdata;
                        state_q <= S_IDLE;
                    end
                end
            endcase
        end
    end
endmodule
