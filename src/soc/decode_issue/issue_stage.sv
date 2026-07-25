`timescale 1ns / 1ps

module issue_stage (
    input  newcore_types::uop_t slot0_i,
    input  newcore_types::uop_t slot1_i,
    input  logic                lane0_ready_i,
    input  logic                lane1_ready_i,
    output newcore_types::uop_t lane0_o,
    output newcore_types::uop_t lane1_o,
    output logic                accept0_o,
    output logic                accept1_o
);
    import newcore_types::*;

    function automatic logic is_mem(input uop_t uop);
        is_mem = (uop.kind == OP_LOAD) || (uop.kind == OP_STORE);
    endfunction

    function automatic logic is_control(input uop_t uop);
        is_control = (uop.kind == OP_BRANCH) || (uop.kind == OP_JUMP);
    endfunction

    function automatic logic reads_rd(input uop_t consumer, input uop_t producer);
        logic hit_rj;
        logic hit_rk;
        begin
            hit_rj = consumer.use_rj && (consumer.rj == producer.rd);
            hit_rk = consumer.use_rk && (consumer.rk == producer.rd);
            reads_rd = producer.valid && producer.rd_we && (producer.rd != 5'd0) && (hit_rj || hit_rk);
        end
    endfunction

    logic second_ok;
    logic waw_hazard;

    assign waw_hazard = slot0_i.valid && slot1_i.valid &&
                        slot0_i.rd_we && slot1_i.rd_we &&
                        (slot0_i.rd != 5'd0) && (slot0_i.rd == slot1_i.rd);

    assign second_ok = slot0_i.valid && slot1_i.valid &&
                       !slot0_i.illegal && !slot1_i.illegal &&
                       !is_control(slot0_i) && !is_control(slot1_i) &&
                       !(is_mem(slot0_i) && is_mem(slot1_i)) &&
                       !reads_rd(slot1_i, slot0_i) &&
                       !waw_hazard;

    always_comb begin
        lane0_o = '0;
        lane1_o = '0;
        accept0_o = 1'b0;
        accept1_o = 1'b0;

        if (slot0_i.valid && lane0_ready_i) begin
            lane0_o = slot0_i;
            accept0_o = 1'b1;
        end

        if (accept0_o && second_ok && lane1_ready_i) begin
            lane1_o = slot1_i;
            accept1_o = 1'b1;
        end
    end
endmodule
