`timescale 1ns / 1ps

module cache_sdp_block_ram #(
    parameter integer WIDTH = 32,
    parameter integer ADDR_BITS = 10
) (
    input  logic                  clk,
    input  logic                  rstn,
    input  logic                  read_valid_i,
    input  logic [ADDR_BITS-1:0]  read_addr_i,
    output logic [WIDTH-1:0]      read_data_o,
    input  logic                  write_valid_i,
    input  logic [ADDR_BITS-1:0]  write_addr_i,
    input  logic [WIDTH-1:0]      write_data_i
);
    localparam integer DEPTH = 1 << ADDR_BITS;

    (* ram_style = "block" *) logic [WIDTH-1:0] memory [0:DEPTH-1];
    logic [WIDTH-1:0] ram_read_data_q;

    // Keep the RAM write port one registered stage behind the cache update
    // selector. The cache controller marks a lookup that overlaps either
    // generation of this write pipeline as a miss. This keeps read-after-write
    // behavior correct without putting address comparators and forwarding
    // muxes on the live tag/data response path.
    logic                 write_valid_q;
    logic [ADDR_BITS-1:0] write_addr_q;
    logic [WIDTH-1:0]     write_data_q;

    assign read_data_o = ram_read_data_q;

    always_ff @(posedge clk) begin
        if (!rstn) begin
            write_valid_q <= 1'b0;
            write_addr_q <= '0;
            write_data_q <= '0;
            ram_read_data_q <= '0;
        end else begin
            if (write_valid_q) begin
                memory[write_addr_q] <= write_data_q;
            end
            write_valid_q <= write_valid_i;
            write_addr_q <= write_addr_i;
            write_data_q <= write_data_i;
            if (read_valid_i) begin
                ram_read_data_q <= memory[read_addr_i];
            end
        end
    end
endmodule

module write_through_word_cache #(
    parameter integer INDEX_BITS = 14
) (
    input  logic        clk,
    input  logic        rstn,

    input  logic        lookup_valid_i,
    input  logic        lookup_cacheable_i,
    input  logic [31:0] lookup_addr_i,
    output logic        lookup_valid_o,
    input  logic        lookup_ready_i,
    output logic        lookup_hit_o,
    output logic [31:0] lookup_data_o,
    output logic        ready_o,

    input  logic        fill_valid_i,
    input  logic [31:0] fill_addr_i,
    input  logic [31:0] fill_data_i,
    output logic        fill_drop_o,

    input  logic        store_valid_i,
    input  logic        store_cacheable_i,
    input  logic [31:0] store_addr_i,
    input  logic [3:0]  store_be_i,
    input  logic [31:0] store_data_i,

    input  logic        invalidate_valid_i,
    input  logic        invalidate_all_i,
    input  logic [31:0] invalidate_addr_i
);
    // Cacheable data reaches one of two 4 MiB SRAM banks. The board bus uses
    // address bit 22 as the bank selector and bits 21:2 as the word address;
    // higher translated-address bits do not change physical SRAM identity.
    localparam integer TAG_BITS = 21 - INDEX_BITS;
    localparam integer COLLISION_FILTER_BITS =
        (INDEX_BITS < 4) ? INDEX_BITS : 4;
    localparam logic [INDEX_BITS-1:0] LAST_INDEX =
        {INDEX_BITS{1'b1}};

    typedef enum logic [2:0] {
        UPDATE_NONE,
        UPDATE_CLEAR,
        UPDATE_INVALIDATE,
        UPDATE_STORE,
        UPDATE_PENDING_FILL,
        UPDATE_CURRENT_FILL
    } update_source_e;

    logic                         clear_active_q;
    logic [INDEX_BITS-1:0]        clear_index_q;

    logic                         pending_fill_valid_q;
    logic [31:0]                  pending_fill_addr_q;
    logic [31:0]                  pending_fill_data_q;

    logic                         pending_store_valid_q;
    logic [INDEX_BITS-1:0]        pending_store_index_q;
    logic [TAG_BITS-1:0]          pending_store_tag_q;
    logic [3:0]                   pending_store_be_q;
    logic [31:0]                  pending_store_data_q;

    logic                         lookup_valid_q;
    logic                         lookup_cacheable_q;
    logic                         lookup_force_miss_q;
    logic [INDEX_BITS-1:0]        lookup_index_q;
    logic [TAG_BITS-1:0]          lookup_tag_q;
    logic [TAG_BITS:0]            tag_read_data;
    logic [31:0]                  data_read_data;

    update_source_e               update_source;
    logic                         update_valid;
    logic                         update_data_valid;
    logic [INDEX_BITS-1:0]        update_index;
    logic [TAG_BITS:0]            update_entry;
    logic [31:0]                  update_data;
    logic                         update_valid_q;
    logic [INDEX_BITS-1:0]        update_index_q;

    logic [INDEX_BITS-1:0]        lookup_index;
    logic [TAG_BITS-1:0]          lookup_tag;
    logic [INDEX_BITS-1:0]        fill_index;
    logic [TAG_BITS-1:0]          fill_tag;
    logic [INDEX_BITS-1:0]        store_index;
    logic [TAG_BITS-1:0]          store_tag;
    logic [INDEX_BITS-1:0]        invalidate_index;
    logic                         lookup_slot_advance;
    logic                         lookup_accept;
    logic                         lookup_status_qualified;
    logic                         lookup_pending_store_collision;
    logic                         lookup_store_collision;
    logic                         lookup_store_full_collision;
    logic                         lookup_update_collision;

    // Keep the full tag while folding address bit 16 into one raw-index bit.
    // This only permutes direct-mapped rows, so every cache access path must
    // use the same function and no false tag hit can be introduced.
    function automatic logic [INDEX_BITS-1:0] cache_index(
        input logic [31:0] addr
    );
        logic [INDEX_BITS-1:0] index_value;
        begin
            index_value = addr[INDEX_BITS+1:2];
            if ((INDEX_BITS == 14) && addr[16]) begin
                index_value = index_value ^ 14'h1000;
            end
            cache_index = index_value;
        end
    endfunction

    assign lookup_index = cache_index(lookup_addr_i);
    assign lookup_tag = lookup_addr_i[22:INDEX_BITS+2];
    assign fill_index = cache_index(fill_addr_i);
    assign fill_tag = fill_addr_i[22:INDEX_BITS+2];
    assign store_index = cache_index(store_addr_i);
    assign store_tag = store_addr_i[22:INDEX_BITS+2];
    assign invalidate_index = cache_index(invalidate_addr_i);
    assign lookup_slot_advance = !lookup_valid_q || lookup_ready_i;
    assign lookup_accept = lookup_valid_i && lookup_slot_advance;
    assign ready_o = !clear_active_q;
    assign lookup_valid_o = lookup_valid_q;
    assign lookup_status_qualified = lookup_valid_q &&
        lookup_cacheable_q && ready_o && !invalidate_all_i;
    assign lookup_pending_store_collision = lookup_status_qualified &&
        pending_store_valid_q &&
        (pending_store_index_q == lookup_index_q) &&
        (pending_store_tag_q == lookup_tag_q);
    assign lookup_store_collision = lookup_pending_store_collision;
    assign lookup_store_full_collision = lookup_pending_store_collision &&
        (pending_store_be_q == 4'b1111);
    // A cache-array update reaches the inferred BRAM one cycle after the
    // controller selects it. A read overlapping either the selected update or
    // that delayed write would observe the old BRAM word, so conservatively
    // report a miss. Comparing a short index fingerprint is sufficient for
    // correctness: every true collision has the same low bits, while a false
    // positive merely falls back to authoritative memory.
    assign lookup_update_collision =
        (update_valid &&
         (update_index[COLLISION_FILTER_BITS-1:0] ==
          lookup_index[COLLISION_FILTER_BITS-1:0])) ||
        (update_valid_q &&
         (update_index_q[COLLISION_FILTER_BITS-1:0] ==
          lookup_index[COLLISION_FILTER_BITS-1:0]));
    assign lookup_hit_o = lookup_status_qualified &&
        (lookup_store_collision
            ? lookup_store_full_collision
            : (!lookup_force_miss_q && tag_read_data[TAG_BITS] &&
               (tag_read_data[TAG_BITS-1:0] == lookup_tag_q)));
    assign lookup_data_o = lookup_pending_store_collision &&
                           (pending_store_be_q == 4'b1111)
            ? pending_store_data_q
            : data_read_data;

    always_comb begin
        update_source = UPDATE_NONE;
        update_valid = 1'b0;
        update_data_valid = 1'b0;
        update_index = '0;
        update_entry = '0;
        update_data = 32'b0;

        if (clear_active_q) begin
            update_source = UPDATE_CLEAR;
            update_valid = 1'b1;
            update_index = clear_index_q;
        end else if (!invalidate_all_i && invalidate_valid_i) begin
            update_source = UPDATE_INVALIDATE;
            update_valid = 1'b1;
            update_index = invalidate_index;
        end else if (!invalidate_all_i && pending_store_valid_q) begin
            update_source = UPDATE_STORE;
            update_valid = 1'b1;
            update_index = pending_store_index_q;
            if (pending_store_be_q == 4'b1111) begin
                update_entry = {1'b1, pending_store_tag_q};
                update_data_valid = 1'b1;
                update_data = pending_store_data_q;
            end
        end else if (!invalidate_all_i && pending_fill_valid_q) begin
            update_source = UPDATE_PENDING_FILL;
            update_valid = 1'b1;
            update_data_valid = 1'b1;
            update_index = cache_index(pending_fill_addr_q);
            update_entry = {
                1'b1,
                pending_fill_addr_q[22:INDEX_BITS+2]
            };
            update_data = pending_fill_data_q;
        end else if (!invalidate_all_i && fill_valid_i) begin
            update_source = UPDATE_CURRENT_FILL;
            update_valid = 1'b1;
            update_data_valid = 1'b1;
            update_index = fill_index;
            update_entry = {1'b1, fill_tag};
            update_data = fill_data_i;
        end
    end

    cache_sdp_block_ram #(
        .WIDTH(TAG_BITS + 1),
        .ADDR_BITS(INDEX_BITS)
    ) u_tag_ram (
        .clk(clk),
        .rstn(rstn),
        .read_valid_i(lookup_slot_advance),
        // The read-enable handshake controls when the BRAM samples this
        // address. Keeping the address independent of lookup release removes
        // the tag-hit -> response-release -> data-address feedback path.
        .read_addr_i(lookup_index),
        .read_data_o(tag_read_data),
        .write_valid_i(update_valid),
        .write_addr_i(update_index),
        .write_data_i(update_entry)
    );

    cache_sdp_block_ram #(
        .WIDTH(32),
        .ADDR_BITS(INDEX_BITS)
    ) u_data_ram (
        .clk(clk),
        .rstn(rstn),
        .read_valid_i(lookup_slot_advance),
        .read_addr_i(lookup_index),
        .read_data_o(data_read_data),
        .write_valid_i(update_valid && update_data_valid),
        .write_addr_i(update_index),
        .write_data_i(update_data)
    );

    always_ff @(posedge clk) begin
        if (!rstn) begin
            clear_active_q <= 1'b1;
            clear_index_q <= '0;
            pending_fill_valid_q <= 1'b0;
            pending_fill_addr_q <= 32'b0;
            pending_fill_data_q <= 32'b0;
            pending_store_valid_q <= 1'b0;
            pending_store_index_q <= '0;
            pending_store_tag_q <= '0;
            pending_store_be_q <= 4'b0;
            pending_store_data_q <= 32'b0;
            update_valid_q <= 1'b0;
            update_index_q <= '0;
            lookup_valid_q <= 1'b0;
            lookup_cacheable_q <= 1'b0;
            lookup_force_miss_q <= 1'b1;
            lookup_index_q <= '0;
            lookup_tag_q <= '0;
            fill_drop_o <= 1'b0;
        end else begin
            fill_drop_o <= 1'b0;
            update_valid_q <= update_valid;
            update_index_q <= update_index;
            if (lookup_ready_i) begin
                lookup_valid_q <= 1'b0;
            end
            if (lookup_accept) begin
                lookup_valid_q <= 1'b1;
                lookup_cacheable_q <= lookup_cacheable_i;
                lookup_force_miss_q <= clear_active_q || invalidate_all_i ||
                    lookup_update_collision;
                lookup_index_q <= lookup_index;
                lookup_tag_q <= lookup_tag;
            end else if (lookup_valid_q && update_valid &&
                         (update_index[COLLISION_FILTER_BITS-1:0] ==
                          lookup_index_q[COLLISION_FILTER_BITS-1:0])) begin
                lookup_force_miss_q <= 1'b1;
            end
            if (invalidate_all_i) begin
                lookup_force_miss_q <= 1'b1;
            end

            if (invalidate_all_i) begin
                clear_active_q <= 1'b1;
                clear_index_q <= '0;
                pending_fill_valid_q <= 1'b0;
                pending_store_valid_q <= 1'b0;
            end else if (clear_active_q) begin
                pending_fill_valid_q <= 1'b0;
                pending_store_valid_q <= 1'b0;
                if (clear_index_q == LAST_INDEX) begin
                    clear_active_q <= 1'b0;
                end else begin
                    clear_index_q <= clear_index_q + 1'b1;
                end
            end else begin
                if (update_source == UPDATE_STORE) begin
                    pending_store_valid_q <= 1'b0;
                end
                if (store_valid_i && store_cacheable_i) begin
                    pending_store_valid_q <= 1'b1;
                    pending_store_index_q <= store_index;
                    pending_store_tag_q <= store_tag;
                    pending_store_be_q <= store_be_i;
                    pending_store_data_q <= store_data_i;
                end

                if (update_source == UPDATE_PENDING_FILL) begin
                    pending_fill_valid_q <= 1'b0;
                end

                if (fill_valid_i &&
                    (update_source != UPDATE_CURRENT_FILL)) begin
                    if (!pending_fill_valid_q ||
                        (update_source == UPDATE_PENDING_FILL)) begin
                        pending_fill_valid_q <= 1'b1;
                        pending_fill_addr_q <= fill_addr_i;
                        pending_fill_data_q <= fill_data_i;
                    end else begin
                        fill_drop_o <= 1'b1;
                    end
                end
            end
        end
    end
endmodule
