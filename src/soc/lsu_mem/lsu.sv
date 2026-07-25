`timescale 1ns / 1ps

module lsu (
    input  logic                 clk,
    input  logic                 rstn,
    input  logic                 req_valid_i,
    output logic                 req_ready_o,
    input  newcore_types::mem_op_e mem_op_i,
    input  logic [31:0]          addr_i,
    input  logic [31:0]          store_data_i,
    output logic                 wb_valid_o,
    output logic [31:0]          wb_data_o,
    output newcore_types::mem_req_t mem_req_o,
    input  logic                 mem_req_ready_i,
    input  newcore_types::mem_rsp_t mem_rsp_i
);
    import newcore_types::*;

    typedef enum logic [1:0] {
        S_IDLE,
        S_LOAD_WAIT,
        S_STORE_WAIT
    } state_e;

    state_e state_q;
    mem_op_e mem_op_q;
    logic [31:0] addr_q;
    logic [31:0] raw_load;
    logic fwd_hit;
    logic [3:0] fwd_be;
    logic [31:0] fwd_data;
    logic sb_empty;
    logic sb_full;
    logic sb_drain_valid;
    logic [31:0] sb_drain_addr;
    logic [1:0] sb_drain_target;
    logic [3:0] sb_drain_be;
    logic [31:0] sb_drain_data;
    logic store_req;

    function automatic logic [3:0] store_be(input mem_op_e op, input logic [1:0] off);
        unique case (op)
            MEM_ST_B: store_be = 4'b0001 << off;
            MEM_ST_H: store_be = off[1] ? 4'b1100 : 4'b0011;
            default:  store_be = 4'b1111;
        endcase
    endfunction

    function automatic logic [31:0] store_wdata(input mem_op_e op, input logic [1:0] off, input logic [31:0] data);
        unique case (op)
            MEM_ST_B: store_wdata = ({4{data[7:0]}} << (off * 8));
            MEM_ST_H: store_wdata = (off[1] ? {data[15:0], 16'b0} : {16'b0, data[15:0]});
            default:  store_wdata = data;
        endcase
    endfunction

    function automatic logic [31:0] extend_load(input mem_op_e op, input logic [1:0] off, input logic [31:0] data);
        logic [7:0] b;
        logic [15:0] h;
        begin
            b = data >> (off * 8);
            h = off[1] ? data[31:16] : data[15:0];
            unique case (op)
                MEM_LD_B:  extend_load = {{24{b[7]}}, b};
                MEM_LD_BU: extend_load = {24'b0, b};
                MEM_LD_H:  extend_load = {{16{h[15]}}, h};
                MEM_LD_HU: extend_load = {16'b0, h};
                default:   extend_load = data;
            endcase
        end
    endfunction

    store_buffer #(.DEPTH(4)) u_store_buffer (
        .clk(clk),
        .rstn(rstn),
        .push_valid_i(req_valid_i && req_ready_o && ((mem_op_i == MEM_ST_B) || (mem_op_i == MEM_ST_H) || (mem_op_i == MEM_ST_W))),
        .push_ready_o(),
        .push_addr_i(addr_i),
        .push_target_i(classify_data_target(addr_i)),
        .push_be_i(store_be(mem_op_i, addr_i[1:0])),
        .push_data_i(store_wdata(mem_op_i, addr_i[1:0], store_data_i)),
        .drain_ready_i(mem_req_ready_i && sb_drain_valid),
        .drain_valid_o(sb_drain_valid),
        .drain_addr_o(sb_drain_addr),
        .drain_target_o(sb_drain_target),
        .drain_be_o(sb_drain_be),
        .drain_data_o(sb_drain_data),
        .fwd_valid_i(req_valid_i && ((mem_op_i == MEM_LD_B) || (mem_op_i == MEM_LD_H) || (mem_op_i == MEM_LD_W) || (mem_op_i == MEM_LD_BU) || (mem_op_i == MEM_LD_HU))),
        .fwd_addr_i(addr_i),
        .fwd_hit_o(fwd_hit),
        .fwd_be_o(fwd_be),
        .fwd_data_o(fwd_data),
        .empty_o(sb_empty),
        .full_o(sb_full)
    );

    always_comb begin
        mem_req_o = '0;
        if (state_q == S_LOAD_WAIT) begin
            mem_req_o.valid = 1'b1;
            mem_req_o.write = 1'b0;
            mem_req_o.be = 4'b1111;
            mem_req_o.addr = addr_q;
        end else if (sb_drain_valid) begin
            mem_req_o.valid = 1'b1;
            mem_req_o.write = 1'b1;
            mem_req_o.be = sb_drain_be;
            mem_req_o.addr = sb_drain_addr;
            mem_req_o.wdata = sb_drain_data;
        end
    end

    assign store_req = (mem_op_i == MEM_ST_B) || (mem_op_i == MEM_ST_H) || (mem_op_i == MEM_ST_W);
    assign req_ready_o = (state_q == S_IDLE) && (!store_req || !sb_full);

    always_comb begin
        raw_load = mem_rsp_i.rdata;
        if (fwd_hit) begin
            raw_load = fwd_data;
        end
    end

    always_ff @(posedge clk) begin
        if (!rstn) begin
            state_q <= S_IDLE;
            mem_op_q <= MEM_NONE;
            addr_q <= 32'b0;
            wb_valid_o <= 1'b0;
            wb_data_o <= 32'b0;
        end else begin
            wb_valid_o <= 1'b0;
            if (state_q == S_IDLE) begin
                if (req_valid_i && !store_req) begin
                    mem_op_q <= mem_op_i;
                    addr_q <= addr_i;
                    if (fwd_hit && ((fwd_be & store_be(MEM_ST_W, addr_i[1:0])) == 4'b1111)) begin
                        wb_valid_o <= 1'b1;
                        wb_data_o <= extend_load(mem_op_i, addr_i[1:0], fwd_data);
                    end else begin
                        state_q <= S_LOAD_WAIT;
                    end
                end
            end else if (state_q == S_LOAD_WAIT) begin
                if (mem_req_ready_i) begin
                    state_q <= S_STORE_WAIT;
                end
            end else begin
                if (mem_rsp_i.valid) begin
                    wb_valid_o <= 1'b1;
                    wb_data_o <= extend_load(mem_op_q, addr_q[1:0], raw_load);
                    state_q <= S_IDLE;
                end
            end
        end
    end
endmodule
