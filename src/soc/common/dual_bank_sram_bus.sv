`timescale 1ns / 1ps

module dual_bank_sram_bus #(
    parameter integer CLK_HZ = 160_000_000,
    parameter integer UART_BAUD = 115_200,
    parameter integer SRAM_READ_WAIT = 3,
    parameter integer BASE_SRAM_READ_WAIT = SRAM_READ_WAIT,
    parameter integer EXT_SRAM_READ_WAIT = SRAM_READ_WAIT,
    parameter integer TAG_WIDTH = 5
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
    input  logic [1:0]  data_req_target_i,
    input  logic [31:0] data_req_wdata_i,
    input  logic [TAG_WIDTH-1:0] data_req_tag_i,
    output logic        data_rsp_valid_o,
    output logic [31:0] data_rsp_rdata_o,

    input  logic        ext_early_read_valid_i,
    input  logic [31:0] ext_early_read_addr_i,
    input  logic [TAG_WIDTH-1:0] ext_early_read_tag_i,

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
    output logic        ext_ram_write_start_o,
    input  logic [31:0] ext_ram_rdata_i,

    input  logic        rxd_i,
    output logic        txd_o
);
    import newcore_types::*;

    typedef enum logic [2:0] {
        BASE_IDLE,
        BASE_DREAD,
        BASE_DWRITE,
        BASE_IREAD_LOW,
        BASE_IREAD_HIGH
    } base_state_e;

    typedef enum logic [1:0] {
        EXT_IDLE,
        EXT_DREAD,
        EXT_DWRITE
    } ext_state_e;

    base_state_e base_state_q;
    ext_state_e  ext_state_q;

    logic [2:0] base_wait_q;
    logic [2:0] ext_wait_q;
    logic [31:0] base_data_addr_q;
    logic [31:0] base_data_wdata_q;
    logic [3:0]  base_data_be_q;
    (* IOB = "TRUE" *) logic [19:0] ext_data_addr_q;
    (* IOB = "TRUE" *) logic [19:0] base_ram_addr_q;
    (* IOB = "TRUE" *) logic [31:0] ext_data_wdata_q;
    logic [3:0]  ext_data_be_q;
    logic [TAG_WIDTH-1:0] ext_early_tag_q;
    logic [31:0] inst_addr_q;
    logic [31:0] inst_low_q;
    logic [31:0] data_rsp_rdata_q;
    (* IOB = "TRUE" *) logic [31:0] ext_ram_rdata_q;
    logic ext_rsp_select_q;

    logic        data_read_pending_q;
    logic        uart_pending_q;
    logic        uart_read_q;
    logic        uart_req_valid;
    logic        uart_req_ready;
    logic        uart_rsp_valid;
    logic [31:0] uart_rsp_rdata;

    logic data_is_uart;
    logic data_is_ext;
    logic base_data_request;
    logic base_data_fire;
    logic ext_data_fire;
    logic uart_data_fire;
    logic inst_fire;
    logic ext_early_start;
    logic ext_early_write_handoff;
    logic ext_early_adopt;
    logic ext_early_adopt_fire;
    logic ext_write_to_read_fire;
    logic ext_read_to_write_ready;
    logic ext_early_unclaimed_q;
    logic ext_early_grace_q;
    logic base_read_start;
    logic ext_read_start;
    logic uart_read_start;
    logic data_read_start;
    logic ext_read_finish;
    logic data_read_finish;

    assign data_is_uart = (data_req_target_i == ADDR_UART);
    assign data_is_ext = (data_req_target_i == ADDR_EXT);
    assign base_data_request = data_req_valid_i && !data_is_uart && !data_is_ext;
    // An early read has no architectural identity until the normal LSU request
    // adopts the same SRAM word. Unclaimed reads are discarded silently.
    assign ext_early_start = ext_early_read_valid_i &&
                             (ext_state_q == EXT_IDLE) &&
                             !data_read_pending_q &&
                             !data_req_valid_i;
    // A completed write may hand the SRAM pins directly to a speculative
    // read. The write still occupies its full cycle, and an architectural
    // request keeps priority over starting an unclaimed read.
    assign ext_early_write_handoff = ext_early_read_valid_i &&
                                     (ext_state_q == EXT_DWRITE) &&
                                     !data_read_pending_q &&
                                     !data_req_valid_i;
    assign ext_early_adopt = data_req_valid_i && data_is_ext &&
                             !data_req_write_i &&
                             (ext_state_q == EXT_DREAD) &&
                             ext_early_unclaimed_q &&
                             (data_req_tag_i == ext_early_tag_q);
    always_comb begin
        if (data_is_uart) begin
            data_req_ready_o = !uart_pending_q && uart_req_ready &&
                               (data_req_write_i || !data_read_pending_q);
        end else if (data_is_ext) begin
            data_req_ready_o = ext_early_adopt ||
                               ((ext_state_q == EXT_IDLE) &&
                                !ext_early_start &&
                                (data_req_write_i || !data_read_pending_q)) ||
                               ((ext_state_q == EXT_DWRITE) &&
                                data_req_write_i) ||
                               ext_read_to_write_ready ||
                               ((EXT_SRAM_READ_WAIT != 0) &&
                                (ext_state_q == EXT_DWRITE) &&
                                !data_req_write_i && !data_read_pending_q);
        end else begin
            data_req_ready_o = (base_state_q == BASE_IDLE) &&
                               (data_req_write_i || !data_read_pending_q);
        end
    end

    assign inst_req_ready_o = (base_state_q == BASE_IDLE) && !base_data_request;
    assign base_data_fire = data_req_valid_i && data_req_ready_o &&
                            !data_is_uart && !data_is_ext;
    assign ext_data_fire = data_req_valid_i && data_req_ready_o && data_is_ext;
    assign ext_ram_write_start_o = ext_data_fire && data_req_write_i;
    assign ext_early_adopt_fire = ext_data_fire && ext_early_adopt;
    assign ext_write_to_read_fire = (EXT_SRAM_READ_WAIT != 0) &&
        data_req_valid_i && data_is_ext &&
        (ext_state_q == EXT_DWRITE) &&
        !data_req_write_i && !data_read_pending_q;
    // A completed architectural read can accept the next ordered store on
    // its response edge. The SRAM remains in read mode for the full current
    // cycle; the registered address, payload, and state take effect only
    // after that edge, so no read/write pin phase is shortened.
    assign ext_read_to_write_ready = data_req_valid_i && data_is_ext &&
        data_req_write_i && (ext_state_q == EXT_DREAD) &&
        (ext_wait_q == 0) && !ext_early_unclaimed_q;
    assign uart_data_fire = data_req_valid_i && data_req_ready_o && data_is_uart;
    assign inst_fire = inst_req_valid_i && inst_req_ready_o;
    assign base_read_start = base_data_fire && !data_req_write_i;
    // An ExtRAM fire in EXT_DREAD is necessarily adoption of the existing
    // early read. Idle and write-to-read fires create new pending tokens.
    assign ext_read_start = ext_data_fire && !data_req_write_i &&
        ((ext_state_q == EXT_IDLE) || ext_write_to_read_fire);
    assign uart_read_start = uart_data_fire && !data_req_write_i;
    assign data_read_start = base_read_start || ext_read_start ||
        uart_read_start || ext_early_start || ext_early_write_handoff;
    assign ext_read_finish = (ext_state_q == EXT_DREAD) &&
        (ext_wait_q == 0) &&
        (!ext_early_unclaimed_q || ext_early_adopt_fire ||
         !ext_early_grace_q);
    assign data_read_finish =
        ((base_state_q == BASE_DREAD) && (base_wait_q == 0)) ||
        ext_read_finish ||
        (uart_rsp_valid && uart_pending_q && uart_read_q);
    assign uart_req_valid = data_req_valid_i && data_is_uart && !uart_pending_q &&
                            (data_req_write_i || !data_read_pending_q);
    assign data_rsp_rdata_o = ext_rsp_select_q
        ? ext_ram_rdata_q
        : data_rsp_rdata_q;
    assign base_ram_addr_o = base_ram_addr_q;

    uart_mmio #(
        .CLK_HZ(CLK_HZ),
        .BAUD(UART_BAUD)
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
        base_ram_wdata_o = 32'b0;
        base_ram_be_n_o = 4'b1111;
        base_ram_ce_n_o = 1'b1;
        base_ram_oe_n_o = 1'b1;
        base_ram_we_n_o = 1'b1;

        unique case (base_state_q)
            BASE_DREAD: begin
                base_ram_be_n_o = 4'b0000;
                base_ram_ce_n_o = 1'b0;
                base_ram_oe_n_o = 1'b0;
            end
            BASE_DWRITE: begin
                base_ram_wdata_o = base_data_wdata_q;
                base_ram_be_n_o = ~base_data_be_q;
                base_ram_ce_n_o = 1'b0;
                base_ram_we_n_o = 1'b0;
            end
            BASE_IREAD_LOW, BASE_IREAD_HIGH: begin
                base_ram_be_n_o = 4'b0000;
                base_ram_ce_n_o = 1'b0;
                base_ram_oe_n_o = 1'b0;
            end
            default: begin
            end
        endcase
    end

    always_comb begin
        ext_ram_addr_o = ext_data_addr_q;
        // The registered write payload drives the IOB continuously. The
        // per-bit top-level T registers determine when it reaches the SRAM.
        ext_ram_wdata_o = ext_data_wdata_q;
        ext_ram_be_n_o = 4'b1111;
        ext_ram_ce_n_o = 1'b1;
        ext_ram_oe_n_o = 1'b1;
        ext_ram_we_n_o = 1'b1;

        // Early reads enter DREAD through registered address and state. This
        // keeps the asynchronous SRAM pins off core arbitration paths and
        // preserves IOB placement for the address register.
        unique case (ext_state_q)
            EXT_DREAD: begin
                ext_ram_be_n_o = 4'b0000;
                ext_ram_ce_n_o = 1'b0;
                ext_ram_oe_n_o = 1'b0;
            end
            EXT_DWRITE: begin
                ext_ram_be_n_o = ~ext_data_be_q;
                ext_ram_ce_n_o = 1'b0;
                ext_ram_we_n_o = 1'b0;
            end
            default: begin
            end
        endcase
    end

    always_ff @(posedge clk) begin
        if (!rstn) begin
            base_state_q <= BASE_IDLE;
            ext_state_q <= EXT_IDLE;
            base_wait_q <= 3'b0;
            ext_wait_q <= 3'b0;
            base_data_addr_q <= 32'b0;
            base_ram_addr_q <= 20'b0;
            base_data_wdata_q <= 32'b0;
            base_data_be_q <= 4'b0;
            ext_data_addr_q <= 20'b0;
            ext_data_wdata_q <= 32'b0;
            ext_data_be_q <= 4'b0;
            ext_early_tag_q <= '0;
            ext_early_unclaimed_q <= 1'b0;
            ext_early_grace_q <= 1'b0;
            inst_addr_q <= 32'b0;
            inst_low_q <= 32'b0;
            data_rsp_rdata_q <= 32'b0;
            ext_ram_rdata_q <= 32'b0;
            ext_rsp_select_q <= 1'b0;
            data_read_pending_q <= 1'b0;
            uart_pending_q <= 1'b0;
            uart_read_q <= 1'b0;
            inst_rsp_valid_o <= 1'b0;
            inst_rsp_data_o <= 64'b0;
            data_rsp_valid_o <= 1'b0;
        end else begin
            inst_rsp_valid_o <= 1'b0;
            data_rsp_valid_o <= 1'b0;
            if (data_read_finish) begin
                data_read_pending_q <= 1'b0;
            end else if (data_read_start) begin
                data_read_pending_q <= 1'b1;
            end
            ext_ram_rdata_q <= ext_ram_rdata_i;
            ext_rsp_select_q <= 1'b0;

            unique case (base_state_q)
                BASE_IDLE: begin
                    base_data_addr_q <= data_req_addr_i;
                    base_data_wdata_q <= data_req_wdata_i;
                    base_data_be_q <= data_req_be_i;
                    // The BaseRAM pins are inactive in IDLE, so preloading the
                    // address here removes request-ready logic from the IOB
                    // address data cone. A real data request or instruction
                    // fetch below still overwrites it on the acceptance edge.
                    base_ram_addr_q <= data_req_addr_i[21:2];
                    if (base_data_fire) begin
                        if (data_req_write_i) begin
                            base_state_q <= BASE_DWRITE;
                        end else begin
                            base_wait_q <= BASE_SRAM_READ_WAIT[2:0];
                            base_state_q <= BASE_DREAD;
                        end
                    end else if (inst_fire) begin
                        inst_addr_q <= {inst_req_addr_i[31:3], 3'b0};
                        base_ram_addr_q <= {inst_req_addr_i[21:3], 1'b0};
                        base_wait_q <= BASE_SRAM_READ_WAIT[2:0];
                        base_state_q <= BASE_IREAD_LOW;
                    end
                end
                BASE_DREAD: begin
                    if (base_wait_q == 0) begin
                        data_rsp_valid_o <= 1'b1;
                        data_rsp_rdata_q <= base_ram_rdata_i;
                        base_state_q <= BASE_IDLE;
                    end else begin
                        base_wait_q <= base_wait_q - 1'b1;
                    end
                end
                BASE_DWRITE: begin
                    base_state_q <= BASE_IDLE;
                end
                BASE_IREAD_LOW: begin
                    if (base_wait_q == 0) begin
                        inst_low_q <= base_ram_rdata_i;
                        base_ram_addr_q <= inst_addr_q[21:2] + 20'd1;
                        base_wait_q <= BASE_SRAM_READ_WAIT[2:0];
                        base_state_q <= BASE_IREAD_HIGH;
                    end else begin
                        base_wait_q <= base_wait_q - 1'b1;
                    end
                end
                default: begin
                    if (base_wait_q == 0) begin
                        inst_rsp_valid_o <= 1'b1;
                        inst_rsp_data_o <= {base_ram_rdata_i, inst_low_q};
                        base_state_q <= BASE_IDLE;
                    end else begin
                        base_wait_q <= base_wait_q - 1'b1;
                    end
                end
            endcase

            unique case (ext_state_q)
                EXT_IDLE: begin
                    ext_early_unclaimed_q <= 1'b0;
                    ext_data_addr_q <= data_req_addr_i[21:2];
                    ext_data_wdata_q <= data_req_wdata_i;
                    ext_data_be_q <= data_req_be_i;
                    if (ext_data_fire) begin
                        if (data_req_write_i) begin
                            ext_state_q <= EXT_DWRITE;
                        end else begin
                            ext_wait_q <= EXT_SRAM_READ_WAIT[2:0];
                            ext_state_q <= EXT_DREAD;
                            ext_early_grace_q <= 1'b0;
                        end
                    end else if (ext_early_start) begin
                        ext_data_addr_q <= ext_early_read_addr_i[21:2];
                        ext_early_tag_q <= ext_early_read_tag_i;
                        ext_wait_q <= EXT_SRAM_READ_WAIT[2:0];
                        ext_state_q <= EXT_DREAD;
                        ext_early_unclaimed_q <= 1'b1;
                        ext_early_grace_q <= 1'b1;
                    end
                end
                EXT_DREAD: begin
                    if (ext_early_adopt_fire) begin
                        ext_early_unclaimed_q <= 1'b0;
                    end
                    if (ext_wait_q == 0) begin
                        if (!ext_early_unclaimed_q || ext_early_adopt_fire) begin
                            data_rsp_valid_o <= 1'b1;
                            ext_rsp_select_q <= 1'b1;
                            if (ext_data_fire && data_req_write_i) begin
                                // Retire the old read response and register
                                // the next store together. DWRITE begins in
                                // the following cycle with a full write pulse.
                                ext_data_addr_q <= data_req_addr_i[21:2];
                                ext_data_wdata_q <= data_req_wdata_i;
                                ext_data_be_q <= data_req_be_i;
                                ext_state_q <= EXT_DWRITE;
                            end else begin
                                ext_state_q <= EXT_IDLE;
                            end
                            ext_early_grace_q <= 1'b0;
                        end else if (ext_early_grace_q) begin
                            // Keep the precharged word for one normal-request
                            // arrival boundary. This is the original wait=1
                            // completion point for late or unclaimed hints.
                            ext_early_grace_q <= 1'b0;
                        end else begin
                            ext_state_q <= EXT_IDLE;
                        end
                    end else begin
                        ext_wait_q <= ext_wait_q - 1'b1;
                    end
                end
                default: begin
                    // Preload the next address throughout DWRITE. The SRAM is
                    // still writing for this cycle, so an absent request can
                    // safely update the address before the state returns idle.
                    // Keeping this unconditional avoids a request-dependent
                    // IOB clock-enable path on the turnaround critical cone.
                    ext_data_addr_q <= data_req_addr_i[21:2];
                    if (ext_data_fire && data_req_write_i) begin
                        // A write may retarget the registered payload while
                        // WE# stays asserted, avoiding an idle write bubble.
                        ext_data_wdata_q <= data_req_wdata_i;
                        ext_data_be_q <= data_req_be_i;
                        ext_state_q <= EXT_DWRITE;
                    end else if (ext_write_to_read_fire) begin
                        // The write has occupied its full SRAM cycle. Retarget
                        // the registered address and start the waiting read
                        // without inserting an idle arbitration cycle.
                        ext_wait_q <= EXT_SRAM_READ_WAIT[2:0];
                        ext_state_q <= EXT_DREAD;
                        ext_early_unclaimed_q <= 1'b0;
                        ext_early_grace_q <= 1'b0;
                    end else if (ext_early_write_handoff) begin
                        ext_data_addr_q <= ext_early_read_addr_i[21:2];
                        ext_early_tag_q <= ext_early_read_tag_i;
                        ext_wait_q <= EXT_SRAM_READ_WAIT[2:0];
                        ext_state_q <= EXT_DREAD;
                        ext_early_unclaimed_q <= 1'b1;
                        ext_early_grace_q <= 1'b0;
                    end else begin
                        ext_state_q <= EXT_IDLE;
                    end
                end
            endcase

            if (uart_data_fire) begin
                uart_pending_q <= 1'b1;
                uart_read_q <= !data_req_write_i;
            end
            if (uart_rsp_valid && uart_pending_q) begin
                uart_pending_q <= 1'b0;
                if (uart_read_q) begin
                    data_rsp_valid_o <= 1'b1;
                    data_rsp_rdata_q <= uart_rsp_rdata;
                end
            end
        end
    end
endmodule
