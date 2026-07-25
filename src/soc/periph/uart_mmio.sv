`timescale 1ns / 1ps

module uart_mmio #(
    parameter integer CLK_HZ = 160_000_000,
    parameter integer BAUD = 115_200
) (
    input  logic        clk,
    input  logic        rstn,
    input  logic        req_valid_i,
    output logic        req_ready_o,
    input  logic        req_write_i,
    input  logic [2:0]  req_addr_i,
    input  logic [31:0] req_wdata_i,
    output logic        rsp_valid_o,
    output logic [31:0] rsp_rdata_o,
    input  logic        rxd_i,
    output logic        txd_o
);
    localparam integer CLKS_PER_BIT = CLK_HZ / BAUD;
    localparam integer BAUD_W = $clog2(CLKS_PER_BIT + 1);
    localparam logic [BAUD_W-1:0] HALF_BIT_COUNT = BAUD_W'(CLKS_PER_BIT / 2);

    typedef enum logic [1:0] {
        TX_IDLE,
        TX_START,
        TX_BITS,
        TX_STOP
    } tx_state_e;

    typedef enum logic [1:0] {
        RX_IDLE,
        RX_START,
        RX_BITS,
        RX_STOP
    } rx_state_e;

    tx_state_e tx_state_q;
    rx_state_e rx_state_q;
    logic [BAUD_W-1:0] tx_cnt_q;
    logic [BAUD_W-1:0] rx_cnt_q;
    logic [2:0] tx_bit_q;
    logic [2:0] rx_bit_q;
    logic [7:0] tx_shift_q;
    logic [7:0] rx_shift_q;
    logic [1:0] rxd_sync_q;
    logic       rx_ready_q;
    logic [7:0] rx_data_q;
    logic [7:0] lcr_q;
    logic [7:0] write_byte;
    logic [7:0] status_byte;
    logic [31:0] status_word;
    logic       tx_busy;
    logic       tx_data_write;
    logic       fire;

    assign tx_busy = (tx_state_q != TX_IDLE);
    always_comb begin
        unique case (req_addr_i[1:0])
            2'd0: write_byte = req_wdata_i[7:0];
            2'd1: write_byte = req_wdata_i[15:8];
            2'd2: write_byte = req_wdata_i[23:16];
            default: write_byte = req_wdata_i[31:24];
        endcase
    end
    assign tx_data_write = req_write_i && (req_addr_i == 3'd0) &&
                           !lcr_q[7];
    assign status_byte = req_addr_i[0]
        ? {2'b0, !tx_busy, 4'b0, rx_ready_q}
        : {6'b0, rx_ready_q, !tx_busy};
    assign status_word = {24'b0, status_byte} <<
                         {req_addr_i[1:0], 3'b000};
    assign req_ready_o = !req_valid_i || !tx_data_write || !tx_busy;
    assign fire = req_valid_i && req_ready_o;

    always_ff @(posedge clk) begin
        if (!rstn) begin
            rsp_valid_o <= 1'b0;
            rsp_rdata_o <= 32'b0;
            rx_ready_q <= 1'b0;
            lcr_q <= 8'b0;
        end else begin
            rsp_valid_o <= fire;
            if (fire) begin
                rsp_rdata_o <= (req_addr_i == 3'd4 || req_addr_i == 3'd5)
                    ? status_word
                    : {24'b0, rx_data_q};
                if (!req_write_i && (req_addr_i == 3'd0) && !lcr_q[7]) begin
                    rx_ready_q <= 1'b0;
                end
                if (req_write_i && (req_addr_i == 3'd3)) begin
                    lcr_q <= write_byte;
                end
            end
            if (rx_state_q == RX_STOP && rx_cnt_q == CLKS_PER_BIT[BAUD_W-1:0] - 1'b1) begin
                rx_ready_q <= 1'b1;
                rx_data_q <= rx_shift_q;
            end
        end
    end

    always_ff @(posedge clk) begin
        if (!rstn) begin
            tx_state_q <= TX_IDLE;
            tx_cnt_q <= '0;
            tx_bit_q <= 3'b0;
            tx_shift_q <= 8'b0;
            txd_o <= 1'b1;
        end else begin
            unique case (tx_state_q)
                TX_IDLE: begin
                    txd_o <= 1'b1;
                    tx_cnt_q <= '0;
                    tx_bit_q <= 3'b0;
                    if (fire && tx_data_write) begin
                        tx_shift_q <= write_byte;
                        tx_state_q <= TX_START;
                    end
                end
                TX_START: begin
                    txd_o <= 1'b0;
                    if (tx_cnt_q == CLKS_PER_BIT[BAUD_W-1:0] - 1'b1) begin
                        tx_cnt_q <= '0;
                        tx_state_q <= TX_BITS;
                    end else begin
                        tx_cnt_q <= tx_cnt_q + 1'b1;
                    end
                end
                TX_BITS: begin
                    txd_o <= tx_shift_q[0];
                    if (tx_cnt_q == CLKS_PER_BIT[BAUD_W-1:0] - 1'b1) begin
                        tx_cnt_q <= '0;
                        tx_shift_q <= {1'b0, tx_shift_q[7:1]};
                        if (tx_bit_q == 3'd7) begin
                            tx_state_q <= TX_STOP;
                        end else begin
                            tx_bit_q <= tx_bit_q + 1'b1;
                        end
                    end else begin
                        tx_cnt_q <= tx_cnt_q + 1'b1;
                    end
                end
                default: begin
                    txd_o <= 1'b1;
                    if (tx_cnt_q == CLKS_PER_BIT[BAUD_W-1:0] - 1'b1) begin
                        tx_cnt_q <= '0;
                        tx_state_q <= TX_IDLE;
                    end else begin
                        tx_cnt_q <= tx_cnt_q + 1'b1;
                    end
                end
            endcase
        end
    end

    always_ff @(posedge clk) begin
        if (!rstn) begin
            rxd_sync_q <= 2'b11;
            rx_state_q <= RX_IDLE;
            rx_cnt_q <= '0;
            rx_bit_q <= 3'b0;
            rx_shift_q <= 8'b0;
        end else begin
            rxd_sync_q <= {rxd_sync_q[0], rxd_i};
            unique case (rx_state_q)
                RX_IDLE: begin
                    rx_cnt_q <= '0;
                    rx_bit_q <= 3'b0;
                    if (!rxd_sync_q[1]) begin
                        rx_state_q <= RX_START;
                    end
                end
                RX_START: begin
                    if (rx_cnt_q == HALF_BIT_COUNT) begin
                        rx_cnt_q <= '0;
                        rx_state_q <= RX_BITS;
                    end else begin
                        rx_cnt_q <= rx_cnt_q + 1'b1;
                    end
                end
                RX_BITS: begin
                    if (rx_cnt_q == CLKS_PER_BIT[BAUD_W-1:0] - 1'b1) begin
                        rx_cnt_q <= '0;
                        rx_shift_q <= {rxd_sync_q[1], rx_shift_q[7:1]};
                        if (rx_bit_q == 3'd7) begin
                            rx_state_q <= RX_STOP;
                        end else begin
                            rx_bit_q <= rx_bit_q + 1'b1;
                        end
                    end else begin
                        rx_cnt_q <= rx_cnt_q + 1'b1;
                    end
                end
                default: begin
                    if (rx_cnt_q == CLKS_PER_BIT[BAUD_W-1:0] - 1'b1) begin
                        rx_cnt_q <= '0;
                        rx_state_q <= RX_IDLE;
                    end else begin
                        rx_cnt_q <= rx_cnt_q + 1'b1;
                    end
                end
            endcase
        end
    end
endmodule
