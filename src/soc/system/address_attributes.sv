`timescale 1ns / 1ps

module address_attributes (
    input  logic [31:0]             virtual_i,
    input  logic                    instruction_i,
    input  logic [31:0]             crmd_i,
    input  logic [31:0]             dmw0_i,
    input  logic [31:0]             dmw1_i,
    output newcore_types::addr_attr_t attr_o
);
    import newcore_types::*;

    logic dmw0_hit;
    logic dmw1_hit;
    logic [31:0] translated;
    logic [1:0] mat;

    assign dmw0_hit = dmw_matches(virtual_i, crmd_i, dmw0_i);
    assign dmw1_hit = dmw_matches(virtual_i, crmd_i, dmw1_i);

    always_comb begin
        translated = translate_virtual_address(virtual_i, crmd_i, dmw0_i, dmw1_i);
        mat = instruction_i ? crmd_i[6:5] : crmd_i[8:7];
        if (dmw0_hit) begin
            mat = dmw0_i[5:4];
        end else if (dmw1_hit) begin
            mat = dmw1_i[5:4];
        end else if (!crmd_i[3] && crmd_i[4]) begin
            // Page-table translation is intentionally outside this compact MMU.
            // Treat an unmatched mapped address as uncacheable until a TLB exists.
            mat = 2'b00;
        end

        attr_o = '0;
        attr_o.valid = 1'b1;
        attr_o.physical = translated;
        attr_o.mmio = !instruction_i && is_uart_mmio_address(translated);
        attr_o.cacheable = !attr_o.mmio && (mat == 2'b01);
        if (attr_o.mmio) begin
            attr_o.target = ADDR_UART;
        end else if (translated[22]) begin
            attr_o.target = ADDR_EXT;
        end else begin
            attr_o.target = ADDR_BASE;
        end
    end
endmodule
