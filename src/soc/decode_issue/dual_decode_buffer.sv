`timescale 1ns / 1ps

module dual_decode_buffer (
    input  logic                       clk,
    input  logic                       rstn,
    input  logic                       flush_i,

    input  newcore_types::uop_t        input0_i,
    input  newcore_types::uop_t        input1_i,
    input  logic                       input0_direct_b_exact_i,
    output logic [1:0]                 input_consume_o,

    output newcore_types::uop_t        output0_o,
    output newcore_types::uop_t        output1_o,
    output logic                       output0_direct_b_exact_o,
    output logic                       output_pair_direct_target_o,
    output logic                       output0_use_rj_o,
    output logic [4:0]                 output0_rj_o,
    output logic                       output0_use_rk_o,
    output logic [4:0]                 output0_rk_o,
    output logic                       output1_use_rj_o,
    output logic [4:0]                 output1_rj_o,
    output logic                       output1_use_rk_o,
    output logic [4:0]                 output1_rk_o,
    input  logic [1:0]                 output_release_i
);
    import newcore_types::*;

    uop_t slot0_q;
    uop_t slot1_q;
    // Keep a dedicated physical copy for the slot-1 register-file index.
    // Direct control issue otherwise shares the high-fanout packed-uop bit.
    (* keep = "true" *) logic [4:0] slot1_rk_direct_q;
    uop_t slot0_next;
    uop_t slot1_next;
    logic slot0_direct_b_exact_q;
    logic slot0_direct_b_exact_next;
    logic pair_target_match_q;
    logic [1:0] count_q;
    logic [1:0] count_next;
    logic [1:0] release_count;
    logic [1:0] remaining_count;
    logic [1:0] input_count;
    logic [1:0] accept_count;
    logic [1:0] free_count;
    logic       wait_for_sequential_pair;

    function automatic logic is_exact_direct_b(input uop_t uop);
        logic [31:0] direct_target;
        begin
            direct_target = uop.pc + uop.imm;
            is_exact_direct_b = uop.valid && !uop.illegal &&
                (uop.kind == OP_JUMP) && (uop.br == BR_ALWAYS) &&
                !uop.rd_we && uop.predicted_taken &&
                (uop.predicted_target == direct_target);
        end
    endfunction

    always_comb begin
        release_count = output_release_i;
        if (release_count > count_q) begin
            release_count = count_q;
        end

        remaining_count = count_q - release_count;
        input_count = 2'd0;
        if (input0_i.valid) begin
            input_count = input1_i.valid ? 2'd2 : 2'd1;
        end
        free_count = 2'd2 - remaining_count;
        accept_count = input_count;
        if (accept_count > free_count) begin
            accept_count = free_count;
        end
        // An odd-word sequential target is normally followed by the first
        // word of the next fetch line one cycle later. Hold it while the
        // buffer is empty so dispatch can recover a full-width pair.
        wait_for_sequential_pair = (remaining_count == 0) &&
            (input_count == 1) &&
            input0_i.pc[2] && !input0_i.predicted_taken;
        if (wait_for_sequential_pair) begin
            accept_count = 2'd0;
        end

        slot0_next = '0;
        slot1_next = '0;
        slot0_direct_b_exact_next = 1'b0;
        unique case (release_count)
            2'd0: begin
                slot0_next = slot0_q;
                slot1_next = slot1_q;
                slot0_direct_b_exact_next = slot0_direct_b_exact_q;
            end
            2'd1: begin
                slot0_next = slot1_q;
                // Re-prove metadata from the already registered uop instead
                // of carrying an input1 certificate across the frontend.
                slot0_direct_b_exact_next = is_exact_direct_b(slot1_q);
            end
            default: begin
                slot0_next = '0;
                slot1_next = '0;
            end
        endcase

        if (accept_count != 0) begin
            if (remaining_count == 0) begin
                slot0_next = input0_i;
                slot0_direct_b_exact_next = input0_direct_b_exact_i;
                if (accept_count == 2) begin
                    slot1_next = input1_i;
                end
            end else begin
                slot1_next = input0_i;
            end
        end

        count_next = remaining_count + accept_count;
        input_consume_o = flush_i ? 2'd0 : accept_count;
        output0_o = (count_q != 0) ? slot0_q : '0;
        output1_o = (count_q == 2) ? slot1_q : '0;
        output0_direct_b_exact_o = (count_q != 0) &&
            slot0_direct_b_exact_q;
        output_pair_direct_target_o = slot0_direct_b_exact_q &&
            pair_target_match_q;
        output0_use_rj_o = slot0_q.use_rj;
        output0_rj_o = slot0_q.rj;
        output0_use_rk_o = slot0_q.use_rk;
        output0_rk_o = slot0_q.rk;
        output1_use_rj_o = slot1_q.use_rj;
        output1_rj_o = slot1_q.rj;
        output1_use_rk_o = slot1_q.use_rk;
        output1_rk_o = slot1_rk_direct_q;
    end

    always_ff @(posedge clk) begin
        if (!rstn || flush_i) begin
            slot0_q <= '0;
            slot1_q <= '0;
            slot1_rk_direct_q <= 5'b0;
            slot0_direct_b_exact_q <= 1'b0;
            pair_target_match_q <= 1'b0;
            count_q <= 2'd0;
        end else begin
            slot0_q <= slot0_next;
            slot1_q <= slot1_next;
            slot1_rk_direct_q <= slot1_next.rk;
            slot0_direct_b_exact_q <= slot0_direct_b_exact_next;
            // Keep the target equality and exact-B proof on parallel FF D
            // cones.  Allocation observes only their registered conjunction.
            pair_target_match_q <= (count_next == 2) && slot1_next.valid &&
                (slot1_next.pc == slot0_next.predicted_target);
            count_q <= count_next;
        end
    end
endmodule
