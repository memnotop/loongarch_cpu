`timescale 1ns / 1ps

module load_address_chain_tracker #(
    parameter integer TAG_WIDTH = 5,
    parameter integer ROB_INDEX_WIDTH = 4
) (
    input  logic                     clk,
    input  logic                     rstn,
    input  logic [1:0]               retire_count_i,
    input  logic                     flush_valid_i,
    input  logic [ROB_INDEX_WIDTH:0] flush_age_i,

    input  logic                     capture0_valid_i,
    input  logic                     capture0_and_i,
    input  logic                     capture0_shift2_i,
    input  logic                     capture0_add_i,
    input  logic [TAG_WIDTH-1:0]     capture0_tag_i,
    input  logic [ROB_INDEX_WIDTH:0] capture0_age_i,
    input  logic [TAG_WIDTH-1:0]     capture0_dependency_i,
    input  logic [31:0]              capture0_base_i,
    input  logic                     capture1_valid_i,
    input  logic                     capture1_and_i,
    input  logic                     capture1_shift2_i,
    input  logic                     capture1_add_i,
    input  logic [TAG_WIDTH-1:0]     capture1_tag_i,
    input  logic [ROB_INDEX_WIDTH:0] capture1_age_i,
    input  logic [TAG_WIDTH-1:0]     capture1_dependency_i,
    input  logic [31:0]              capture1_base_i,

    input  logic                     launch0_valid_i,
    input  logic [TAG_WIDTH-1:0]     launch0_tag_i,
    input  logic [31:0]              launch0_xor_i,
    input  logic                     launch1_valid_i,
    input  logic [TAG_WIDTH-1:0]     launch1_tag_i,
    input  logic [31:0]              launch1_xor_i,

    output logic                     preview_valid_o,
    output logic [TAG_WIDTH-1:0]     preview_tag_o,
    output logic [31:0]              preview_addr_o
);
    localparam integer COMPONENT_DEPTH = 4;
    localparam integer COMPONENT_INDEX_WIDTH = 2;
    localparam integer CHAIN_DEPTH = 2;

    logic                     and_valid_q [COMPONENT_DEPTH-1:0];
    logic [TAG_WIDTH-1:0]     and_tag_q [COMPONENT_DEPTH-1:0];
    logic [ROB_INDEX_WIDTH:0] and_age_q [COMPONENT_DEPTH-1:0];
    logic [TAG_WIDTH-1:0]     and_dependency_q [COMPONENT_DEPTH-1:0];
    logic [31:0]              and_mask_q [COMPONENT_DEPTH-1:0];
    logic                     shift_valid_q [COMPONENT_DEPTH-1:0];
    logic [TAG_WIDTH-1:0]     shift_tag_q [COMPONENT_DEPTH-1:0];
    logic [ROB_INDEX_WIDTH:0] shift_age_q [COMPONENT_DEPTH-1:0];
    logic [TAG_WIDTH-1:0]     shift_dependency_q [COMPONENT_DEPTH-1:0];

    logic                     chain_valid_q [CHAIN_DEPTH-1:0];
    logic [TAG_WIDTH-1:0]     chain_tag_q [CHAIN_DEPTH-1:0];
    logic [ROB_INDEX_WIDTH:0] chain_age_q [CHAIN_DEPTH-1:0];
    logic [TAG_WIDTH-1:0]     chain_dependency_q [CHAIN_DEPTH-1:0];
    logic [31:0]              chain_base_q [CHAIN_DEPTH-1:0];
    logic [31:0]              chain_mask_q [CHAIN_DEPTH-1:0];

    logic [COMPONENT_INDEX_WIDTH-1:0] and_write_ptr_q;
    logic [COMPONENT_INDEX_WIDTH-1:0] shift_write_ptr_q;
    logic                             chain_write_ptr_q;

    logic                     capture0_shift_found;
    logic [TAG_WIDTH-1:0]     capture0_and_tag;
    logic                     capture0_and_found;
    logic [TAG_WIDTH-1:0]     capture0_xor_dependency;
    logic [31:0]              capture0_mask;
    logic                     capture0_chain_valid;
    logic                     capture1_shift_found;
    logic [TAG_WIDTH-1:0]     capture1_and_tag;
    logic                     capture1_and_found;
    logic [TAG_WIDTH-1:0]     capture1_xor_dependency;
    logic [31:0]              capture1_mask;
    logic                     capture1_chain_valid;

    logic [CHAIN_DEPTH-1:0] launch0_match;
    logic [CHAIN_DEPTH-1:0] launch1_match;
    logic                   use_launch0;
    logic                   use_launch1;
    logic                   preview_select0;
    logic                   preview_select1;
    logic [31:0]            selected_xor;
    logic [ROB_INDEX_WIDTH:0] retire_count_wide;

    integer lookup0_index;
    integer lookup1_index;
    integer launch_index;
    integer state_index;

    function automatic logic [ROB_INDEX_WIDTH:0] age_after_retire(
        input logic [ROB_INDEX_WIDTH:0] age,
        input logic [1:0] retired
    );
        logic [ROB_INDEX_WIDTH:0] retired_wide;
        begin
            retired_wide = '0;
            retired_wide[1:0] = retired;
            age_after_retire = age - retired_wide;
        end
    endfunction

    always_comb begin
        capture0_shift_found = 1'b0;
        capture0_and_tag = '0;
        for (lookup0_index = 0; lookup0_index < COMPONENT_DEPTH;
             lookup0_index = lookup0_index + 1) begin
            if (shift_valid_q[lookup0_index] &&
                (shift_tag_q[lookup0_index] == capture0_dependency_i)) begin
                capture0_shift_found = 1'b1;
                capture0_and_tag = shift_dependency_q[lookup0_index];
            end
        end
        if (capture1_valid_i && capture1_shift2_i &&
            (capture1_tag_i == capture0_dependency_i)) begin
            capture0_shift_found = 1'b1;
            capture0_and_tag = capture1_dependency_i;
        end

        capture0_and_found = 1'b0;
        capture0_xor_dependency = '0;
        capture0_mask = 32'b0;
        for (lookup0_index = 0; lookup0_index < COMPONENT_DEPTH;
             lookup0_index = lookup0_index + 1) begin
            if (and_valid_q[lookup0_index] &&
                (and_tag_q[lookup0_index] == capture0_and_tag)) begin
                capture0_and_found = 1'b1;
                capture0_xor_dependency = and_dependency_q[lookup0_index];
                capture0_mask = and_mask_q[lookup0_index];
            end
        end
        if (capture1_valid_i && capture1_and_i &&
            (capture1_tag_i == capture0_and_tag)) begin
            capture0_and_found = 1'b1;
            capture0_xor_dependency = capture1_dependency_i;
            capture0_mask = capture1_base_i;
        end
        capture0_chain_valid = capture0_valid_i && capture0_add_i &&
            capture0_shift_found && capture0_and_found &&
            ((capture0_base_i & (capture0_mask << 2)) == 32'b0);
    end

    always_comb begin
        capture1_shift_found = 1'b0;
        capture1_and_tag = '0;
        for (lookup1_index = 0; lookup1_index < COMPONENT_DEPTH;
             lookup1_index = lookup1_index + 1) begin
            if (shift_valid_q[lookup1_index] &&
                (shift_tag_q[lookup1_index] == capture1_dependency_i)) begin
                capture1_shift_found = 1'b1;
                capture1_and_tag = shift_dependency_q[lookup1_index];
            end
        end
        if (capture0_valid_i && capture0_shift2_i &&
            (capture0_tag_i == capture1_dependency_i)) begin
            capture1_shift_found = 1'b1;
            capture1_and_tag = capture0_dependency_i;
        end

        capture1_and_found = 1'b0;
        capture1_xor_dependency = '0;
        capture1_mask = 32'b0;
        for (lookup1_index = 0; lookup1_index < COMPONENT_DEPTH;
             lookup1_index = lookup1_index + 1) begin
            if (and_valid_q[lookup1_index] &&
                (and_tag_q[lookup1_index] == capture1_and_tag)) begin
                capture1_and_found = 1'b1;
                capture1_xor_dependency = and_dependency_q[lookup1_index];
                capture1_mask = and_mask_q[lookup1_index];
            end
        end
        if (capture0_valid_i && capture0_and_i &&
            (capture0_tag_i == capture1_and_tag)) begin
            capture1_and_found = 1'b1;
            capture1_xor_dependency = capture0_dependency_i;
            capture1_mask = capture0_base_i;
        end
        capture1_chain_valid = capture1_valid_i && capture1_add_i &&
            capture1_shift_found && capture1_and_found &&
            ((capture1_base_i & (capture1_mask << 2)) == 32'b0);
    end

    always_comb begin
        for (launch_index = 0; launch_index < CHAIN_DEPTH;
             launch_index = launch_index + 1) begin
            launch0_match[launch_index] = chain_valid_q[launch_index] &&
                launch0_valid_i &&
                (chain_dependency_q[launch_index] == launch0_tag_i);
            launch1_match[launch_index] = chain_valid_q[launch_index] &&
                launch1_valid_i &&
                (chain_dependency_q[launch_index] == launch1_tag_i);
        end
    end

    assign use_launch0 = |launch0_match;
    assign use_launch1 = !use_launch0 && (|launch1_match);
    assign preview_select0 = (use_launch0 && launch0_match[0]) ||
        (use_launch1 && launch1_match[0]);
    assign preview_select1 = !preview_select0 &&
        ((use_launch0 && launch0_match[1]) ||
         (use_launch1 && launch1_match[1]));
    assign selected_xor = use_launch1 ? launch1_xor_i : launch0_xor_i;
    assign retire_count_wide =
        {{(ROB_INDEX_WIDTH - 1){1'b0}}, retire_count_i};
    assign preview_valid_o = preview_select0 || preview_select1;
    assign preview_tag_o = preview_select0
        ? chain_tag_q[0]
        : chain_tag_q[1];
    assign preview_addr_o = (preview_select0
        ? chain_base_q[0]
        : chain_base_q[1]) |
        ((selected_xor & (preview_select0
            ? chain_mask_q[0]
            : chain_mask_q[1])) << 2);

    always_ff @(posedge clk) begin
        if (!rstn) begin
            and_write_ptr_q <= '0;
            shift_write_ptr_q <= '0;
            chain_write_ptr_q <= 1'b0;
            for (state_index = 0; state_index < COMPONENT_DEPTH;
                 state_index = state_index + 1) begin
                and_valid_q[state_index] <= 1'b0;
                and_tag_q[state_index] <= '0;
                and_age_q[state_index] <= '0;
                and_dependency_q[state_index] <= '0;
                and_mask_q[state_index] <= 32'b0;
                shift_valid_q[state_index] <= 1'b0;
                shift_tag_q[state_index] <= '0;
                shift_age_q[state_index] <= '0;
                shift_dependency_q[state_index] <= '0;
            end
            for (state_index = 0; state_index < CHAIN_DEPTH;
                 state_index = state_index + 1) begin
                chain_valid_q[state_index] <= 1'b0;
                chain_tag_q[state_index] <= '0;
                chain_age_q[state_index] <= '0;
                chain_dependency_q[state_index] <= '0;
                chain_base_q[state_index] <= 32'b0;
                chain_mask_q[state_index] <= 32'b0;
            end
        end else begin
            for (state_index = 0; state_index < COMPONENT_DEPTH;
                 state_index = state_index + 1) begin
                if (and_valid_q[state_index] && (retire_count_i != 0)) begin
                    if (and_age_q[state_index] < retire_count_wide) begin
                        and_valid_q[state_index] <= 1'b0;
                    end else begin
                        and_age_q[state_index] <= age_after_retire(
                            and_age_q[state_index], retire_count_i
                        );
                    end
                end
                if (shift_valid_q[state_index] && (retire_count_i != 0)) begin
                    if (shift_age_q[state_index] < retire_count_wide) begin
                        shift_valid_q[state_index] <= 1'b0;
                    end else begin
                        shift_age_q[state_index] <= age_after_retire(
                            shift_age_q[state_index], retire_count_i
                        );
                    end
                end
                if (flush_valid_i && and_valid_q[state_index] &&
                    (and_age_q[state_index] > flush_age_i)) begin
                    and_valid_q[state_index] <= 1'b0;
                end
                if (flush_valid_i && shift_valid_q[state_index] &&
                    (shift_age_q[state_index] > flush_age_i)) begin
                    shift_valid_q[state_index] <= 1'b0;
                end
            end
            for (state_index = 0; state_index < CHAIN_DEPTH;
                 state_index = state_index + 1) begin
                if (chain_valid_q[state_index] && (retire_count_i != 0)) begin
                    if (chain_age_q[state_index] < retire_count_wide) begin
                        chain_valid_q[state_index] <= 1'b0;
                    end else begin
                        chain_age_q[state_index] <= age_after_retire(
                            chain_age_q[state_index], retire_count_i
                        );
                    end
                end
                if (flush_valid_i && chain_valid_q[state_index] &&
                    (chain_age_q[state_index] > flush_age_i)) begin
                    chain_valid_q[state_index] <= 1'b0;
                end
            end
            if (preview_select0) begin
                chain_valid_q[0] <= 1'b0;
            end else if (preview_select1) begin
                chain_valid_q[1] <= 1'b0;
            end
            if (capture0_valid_i && capture0_and_i) begin
                and_valid_q[and_write_ptr_q] <= 1'b1;
                and_tag_q[and_write_ptr_q] <= capture0_tag_i;
                and_age_q[and_write_ptr_q] <= capture0_age_i;
                and_dependency_q[and_write_ptr_q] <= capture0_dependency_i;
                and_mask_q[and_write_ptr_q] <= capture0_base_i;
            end
            if (capture1_valid_i && capture1_and_i) begin
                and_valid_q[and_write_ptr_q +
                    (capture0_valid_i && capture0_and_i)] <= 1'b1;
                and_tag_q[and_write_ptr_q +
                    (capture0_valid_i && capture0_and_i)] <= capture1_tag_i;
                and_age_q[and_write_ptr_q +
                    (capture0_valid_i && capture0_and_i)] <= capture1_age_i;
                and_dependency_q[and_write_ptr_q +
                    (capture0_valid_i && capture0_and_i)] <=
                    capture1_dependency_i;
                and_mask_q[and_write_ptr_q +
                    (capture0_valid_i && capture0_and_i)] <= capture1_base_i;
            end
            and_write_ptr_q <= and_write_ptr_q +
                (capture0_valid_i && capture0_and_i) +
                (capture1_valid_i && capture1_and_i);

            if (capture0_valid_i && capture0_shift2_i) begin
                shift_valid_q[shift_write_ptr_q] <= 1'b1;
                shift_tag_q[shift_write_ptr_q] <= capture0_tag_i;
                shift_age_q[shift_write_ptr_q] <= capture0_age_i;
                shift_dependency_q[shift_write_ptr_q] <=
                    capture0_dependency_i;
            end
            if (capture1_valid_i && capture1_shift2_i) begin
                shift_valid_q[shift_write_ptr_q +
                    (capture0_valid_i && capture0_shift2_i)] <= 1'b1;
                shift_tag_q[shift_write_ptr_q +
                    (capture0_valid_i && capture0_shift2_i)] <= capture1_tag_i;
                shift_age_q[shift_write_ptr_q +
                    (capture0_valid_i && capture0_shift2_i)] <= capture1_age_i;
                shift_dependency_q[shift_write_ptr_q +
                    (capture0_valid_i && capture0_shift2_i)] <=
                    capture1_dependency_i;
            end
            shift_write_ptr_q <= shift_write_ptr_q +
                (capture0_valid_i && capture0_shift2_i) +
                (capture1_valid_i && capture1_shift2_i);

            if (capture0_chain_valid) begin
                chain_valid_q[chain_write_ptr_q] <= 1'b1;
                chain_tag_q[chain_write_ptr_q] <= capture0_tag_i;
                chain_age_q[chain_write_ptr_q] <= capture0_age_i;
                chain_dependency_q[chain_write_ptr_q] <=
                    capture0_xor_dependency;
                chain_base_q[chain_write_ptr_q] <= capture0_base_i;
                chain_mask_q[chain_write_ptr_q] <= capture0_mask;
            end
            if (capture1_chain_valid) begin
                chain_valid_q[chain_write_ptr_q + capture0_chain_valid] <= 1'b1;
                chain_tag_q[chain_write_ptr_q + capture0_chain_valid] <=
                    capture1_tag_i;
                chain_age_q[chain_write_ptr_q + capture0_chain_valid] <=
                    capture1_age_i;
                chain_dependency_q[chain_write_ptr_q +
                    capture0_chain_valid] <= capture1_xor_dependency;
                chain_base_q[chain_write_ptr_q + capture0_chain_valid] <=
                    capture1_base_i;
                chain_mask_q[chain_write_ptr_q + capture0_chain_valid] <=
                    capture1_mask;
            end
            chain_write_ptr_q <= chain_write_ptr_q +
                capture0_chain_valid + capture1_chain_valid;
        end
    end
endmodule
