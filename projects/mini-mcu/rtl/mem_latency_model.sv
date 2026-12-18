// -----------------------------------------------------------------------------
// SPDX-License-Identifier: Apache-2.0
//
// Description:
//   Latency model of the memory hierarchy behind the L1 caches of the core: a
//   second-level memory (L2), a third-level memory (L3) and the main memory
//   (DRAM). It sits on the AXI4 bus of the CPU subsystem, in front of the
//   crossbar, and holds no data: every access still reads and writes the RAM,
//   and the model only decides after how many clock cycles the answer goes
//   back to the core. The sizes and the latencies are constants of
//   top_mini_mcu_pkg. model_i selects the model and must not change while the
//   system runs:
//
//     MEM_MODEL_FLAT   no model: the bus is passed through unchanged.
//     MEM_MODEL_CACHE  L2 and L3 are caches, shared by instructions and data.
//                      An access is answered by the first level that holds its
//                      line: L2, then L3, then the DRAM. With
//                      MEM_LATENCY_CUMULATIVE it pays the levels it was looked
//                      for in as well, because that search is in order. Only
//                      the line numbers are kept, per set, with the order of
//                      their last use. A line that is not in a level is put
//                      there, in place of the line of its set unused for
//                      longest. Neither level is told what the other drops.
//     MEM_MODEL_WARM   as MEM_MODEL_CACHE, but the first access to a line takes
//                      the latency of L2, as if the caches had held it before
//                      the run. Against MEM_MODEL_CACHE, it shows what the
//                      empty caches at the start cost.
//     MEM_MODEL_SPM    L2 and L3 are scratchpads that always hold what is asked
//                      of them, loaded in advance by a DMA engine that is not
//                      modelled: a data access takes the latency of L2 and an
//                      instruction fetch that of L3, whatever the address. A
//                      scratchpad is addressed, not searched, so nothing is
//                      added for the level it is not in.
//
//   Only accesses to the RAM have a latency; those to the boot ROM, the debug
//   memory and the peripherals keep their timing.
//
//   Timing: the first beat of a read is valid at the port of the core, and so
//   is the response of a write, <latency> cycles after the cycle of its address
//   handshake. Further beats of a read burst follow as the bus gives them. The
//   level is found with the address of the first beat. Requests go to the bus
//   at once, so the RAM is always up to date, and the answers of the bus wait
//   here until they are due. Any number of accesses can wait for their latency
//   at the same time. Write responses go back as soon as each one is due, in
//   any order. Read data waits in two queues, one for instruction fetches and
//   one for data reads, which do not hold each other up; each gives its data
//   back in the order the bus gave it, and a burst is not interrupted. The
//   moment an answer is due, and a waiting write response, are kept per AXI
//   ID: the caches of the core never have two reads, or two writes, with the
//   same ID under way.
//
//   An access is an instruction fetch when the top bit of its ID is 0: the
//   cache subsystem of the core (cva6_hpdcache_subsystem_axi_arbiter) sets it
//   to 0 for the reads of the instruction cache and to 1 for all accesses of
//   the data cache.
//
//   stat_q counts the accesses to the RAM by kind (0 instruction read, 1 data
//   read, 2 data write) and by level (0 L2, 1 L3, 2 DRAM; all in 2 without a
//   model), and first_q, by kind, those that were the first to their line, for
//   the testbench to print. With MEM_MODEL_CACHE the first accesses are part
//   of the DRAM count, with MEM_MODEL_WARM of the L2 count.
//
//   The model is for simulation only: it is not meant to be synthesized.
// -----------------------------------------------------------------------------

`timescale 1 ns/1 ps

module mem_latency_model
    import top_mini_mcu_pkg::*;
    import top_mini_mcu_bus_pkg::*;
(
    input  logic          clk_i,
    input  logic          rst_ni,
    input  mem_model_e    model_i,
    input  axi_mst_req_t  slv_req_i,
    output axi_mst_resp_t slv_resp_o,
    output axi_mst_req_t  mst_req_o,
    input  axi_mst_resp_t mst_resp_i
);

    localparam int R_FIFO_DEPTH = 8;
    localparam int NUM_IDS      = 2 ** AXI_ID_WIDTH_MST;

    localparam int NUM_KINDS  = 3;
    localparam int KIND_INSTR = 0;
    localparam int KIND_READ  = 1;
    localparam int KIND_WRITE = 2;

    localparam int NUM_LEVELS = 3;
    localparam int LEVEL_L2   = 0;
    localparam int LEVEL_L3   = 1;
    localparam int LEVEL_DRAM = 2;

    localparam int OFFSET_WIDTH = $clog2(MEM_LINE_SIZE);
    localparam int LINE_WIDTH   = $clog2(RAM_SIZE) - OFFSET_WIDTH;
    localparam int L2_SETS      = L2_SIZE / (MEM_LINE_SIZE * L2_WAYS);
    localparam int L3_SETS      = L3_SIZE / (MEM_LINE_SIZE * L3_WAYS);
    localparam int L3_BASE      = L2_SETS * L2_WAYS;
    localparam int NUM_LINES    = L3_BASE + L3_SETS * L3_WAYS;

    typedef logic [LINE_WIDTH-1:0] line_t;
    typedef logic [          31:0] cycle_t;

    logic flat;
    logic ar_hs;
    logic aw_hs;

    // The lines that L2 and L3 hold, L2 first: set after set, way after way.
    // The age of a way is its rank in its set by last use, 0 for the latest.
    logic       line_valid [NUM_LINES];
    line_t      line_tag   [NUM_LINES];
    logic [7:0] line_age   [NUM_LINES];

    // The lines of the RAM that an access has asked for since the reset.
    logic line_seen [2 ** LINE_WIDTH];
    logic access_first;

    cycle_t cycle_q;
    cycle_t rd_due_q [NUM_IDS];
    cycle_t wr_due_q [NUM_IDS];

    // Read data: queue 0 for instruction fetches, queue 1 for data reads.
    axi_mst_r_chan_t [1:0] r_head;
    logic            [1:0] r_full;
    logic            [1:0] r_empty;
    logic            [1:0] r_due;
    logic            [1:0] r_first_q;
    logic                  r_class;
    logic                  r_sel;
    logic                  r_lock_q;
    logic                  r_lock_sel_q;
    logic                  r_valid;
    axi_mst_r_chan_t       r_out;

    axi_mst_b_chan_t [NUM_IDS-1:0] b_wait_q;
    logic            [NUM_IDS-1:0] b_wait_valid_q;
    logic            [NUM_IDS-1:0] b_wait_due;
    axi_id_mst_t                   b_wait_id;
    axi_mst_b_chan_t               b_out;
    logic                          b_valid;
    logic                          b_pass;

    longint unsigned stat_q  [NUM_KINDS][NUM_LEVELS];
    longint unsigned first_q [NUM_KINDS];

    /* verilator lint_off UNUSEDSIGNAL */
    function automatic logic reached(input cycle_t due);
        cycle_t ahead = cycle_q - due;
        return !ahead[31];
    endfunction

    function automatic logic in_ram(input axi_addr_t addr);
        return addr >= RAM_BASE && addr < RAM_BASE + RAM_SIZE;
    endfunction
    /* verilator lint_on UNUSEDSIGNAL */

    // The cycles an access waits. With MEM_LATENCY_CUMULATIVE the levels looked
    // in on the way are paid too, because a cache hierarchy is searched in
    // order; scratchpads are addressed and not searched, so they are never
    // charged for a level they did not use.
    function automatic int latency_of(input int level);
        logic walked = MEM_LATENCY_CUMULATIVE && model_i != MEM_MODEL_SPM;
        case (level)
            LEVEL_L2: return L2_LATENCY;
            LEVEL_L3: return walked ? L2_LATENCY + L3_LATENCY : L3_LATENCY;
            default:  return walked ? L2_LATENCY + L3_LATENCY + DRAM_LATENCY : DRAM_LATENCY;
        endcase
    endfunction

    // Looks a line up in one cache, puts it there if it is missing, and marks
    // it as the latest used of its set. Returns whether it was there.
    /* verilator lint_off BLKSEQ */
    function automatic logic cache_access(input int base, input int sets, input int ways, input line_t line);
        int         first = base + (int'(line) % sets) * ways;
        int         way   = -1;
        logic       hit;
        logic [7:0] age;
        for (int w = 0; w < ways; w++) begin
            if (line_valid[first+w] && line_tag[first+w] == line) begin
                way = w;
            end
        end
        hit = way >= 0;
        if (!hit) begin
            for (int w = ways - 1; w >= 0; w--) begin
                if (!line_valid[first+w]) begin
                    way = w;
                end
            end
        end
        if (way < 0) begin
            for (int w = 0; w < ways; w++) begin
                if (int'(line_age[first+w]) == ways - 1) begin
                    way = w;
                end
            end
        end
        age = line_age[first+way];
        for (int w = 0; w < ways; w++) begin
            if (line_age[first+w] < age) begin
                line_age[first+w] = line_age[first+w] + 8'd1;
            end
        end
        line_valid[first+way] = 1'b1;
        line_tag[first+way]   = line;
        line_age[first+way]   = '0;
        return hit;
    endfunction

    // The level that answers an access to the RAM, with the caches brought up
    // to date. access_first tells whether it was the first access to its line.
    /* verilator lint_off UNUSEDSIGNAL */
    function automatic int access(input logic instr, input axi_addr_t addr);
        axi_addr_t offset = addr - RAM_BASE;
        line_t     line   = offset[OFFSET_WIDTH+:LINE_WIDTH];
        access_first = 1'b0;
        case (model_i)
            MEM_MODEL_CACHE, MEM_MODEL_WARM: begin
                access_first    = !line_seen[line];
                line_seen[line] = 1'b1;
                if (cache_access(0, L2_SETS, L2_WAYS, line)) begin
                    return LEVEL_L2;
                end
                if (cache_access(L3_BASE, L3_SETS, L3_WAYS, line)) begin
                    return LEVEL_L3;
                end
                return access_first && model_i == MEM_MODEL_WARM ? LEVEL_L2 : LEVEL_DRAM;
            end
            MEM_MODEL_SPM: return instr ? LEVEL_L3 : LEVEL_L2;
            default:       return LEVEL_DRAM;
        endcase
    endfunction
    /* verilator lint_on UNUSEDSIGNAL */
    /* verilator lint_on BLKSEQ */

    assign flat = model_i == MEM_MODEL_FLAT;

    assign ar_hs = slv_req_i.ar_valid && mst_resp_i.ar_ready;
    assign aw_hs = slv_req_i.aw_valid && mst_resp_i.aw_ready;

    // Requests go to the bus as they are. Its answers are taken as soon as
    // they come, unless the queue for its read data is full.
    assign r_class = mst_resp_i.r.id[AXI_ID_WIDTH_MST-1];

    always_comb begin
        mst_req_o = slv_req_i;
        if (!flat) begin
            mst_req_o.r_ready = !r_full[r_class];
            mst_req_o.b_ready = 1'b1;
        end
    end

    // Read data leaves its queue when it is due. Of a burst, only the first
    // beat waits, and the other queue waits until the burst has ended. When
    // both queues have data that is due, the data read goes first.
    always_comb begin
        for (int c = 0; c < 2; c++) begin
            r_due[c] = !r_empty[c] && (!r_first_q[c] || reached(rd_due_q[r_head[c].id]));
        end
    end

    assign r_sel   = r_lock_q ? r_lock_sel_q : r_due[1];
    assign r_valid = r_due[r_sel];
    assign r_out   = r_head[r_sel];

    // A waiting write response that is due goes first, the one with the lowest
    // ID if there are several. With none, a response of the bus that is due
    // already is passed on in the cycle it comes: an access without latency
    // keeps its timing.
    always_comb begin
        b_wait_id = '0;
        for (int i = NUM_IDS - 1; i >= 0; i--) begin
            b_wait_due[i] = b_wait_valid_q[i] && reached(wr_due_q[i]);
            if (b_wait_due[i]) begin
                b_wait_id = axi_id_mst_t'(i);
            end
        end
    end

    assign b_pass  = b_wait_due == '0 && mst_resp_i.b_valid && reached(wr_due_q[mst_resp_i.b.id]);
    assign b_valid = b_wait_due != '0 || b_pass;
    assign b_out   = b_pass ? mst_resp_i.b : b_wait_q[b_wait_id];

    always_comb begin
        slv_resp_o = mst_resp_i;
        if (!flat) begin
            slv_resp_o.r       = r_out;
            slv_resp_o.r_valid = r_valid;
            slv_resp_o.b       = b_out;
            slv_resp_o.b_valid = b_valid;
        end
    end

    // A queue passes read data on in the cycle it comes when it is empty: an
    // access without latency keeps its timing.
    for (genvar c = 0; c < 2; c++) begin : gen_r_fifo
        /* verilator lint_off PINCONNECTEMPTY */
        fifo_v3 #(
            .FALL_THROUGH(1'b1),
            .DEPTH       (R_FIFO_DEPTH),
            .dtype       (axi_mst_r_chan_t)
        ) r_fifo_i (
            .clk_i     (clk_i),
            .rst_ni    (rst_ni),
            .flush_i   (1'b0),
            .testmode_i(1'b0),
            .full_o    (r_full[c]),
            .empty_o   (r_empty[c]),
            .usage_o   (),
            .data_i    (mst_resp_i.r),
            .push_i    (!flat && mst_resp_i.r_valid && r_class == 1'(c) && !r_full[c]),
            .data_o    (r_head[c]),
            .pop_i     (!flat && r_valid && slv_req_i.r_ready && r_sel == 1'(c))
        );
        /* verilator lint_on PINCONNECTEMPTY */
    end

    // An access outside the RAM is due at once. An atomic burst is a write
    // that also answers with read data.
    /* verilator lint_off BLKSEQ */
    always_ff @(posedge clk_i or negedge rst_ni) begin
        int     kind;
        int     level;
        cycle_t due;
        if (!rst_ni) begin
            cycle_q        <= '0;
            r_first_q      <= '1;
            r_lock_q       <= 1'b0;
            r_lock_sel_q   <= 1'b0;
            first_q        <= '{default: '0};
            b_wait_q       <= '0;
            b_wait_valid_q <= '0;
            for (int i = 0; i < NUM_IDS; i++) begin
                rd_due_q[i] <= '0;
                wr_due_q[i] <= '0;
            end
            for (int k = 0; k < NUM_KINDS; k++) begin
                for (int l = 0; l < NUM_LEVELS; l++) begin
                    stat_q[k][l] <= '0;
                end
            end
            for (int i = 0; i < NUM_LINES; i++) begin
                line_valid[i] = 1'b0;
                line_tag[i]   = '0;
                line_age[i]   = 8'(i < L3_BASE ? i % L2_WAYS : (i - L3_BASE) % L3_WAYS);
            end
            for (int i = 0; i < 2 ** LINE_WIDTH; i++) begin
                line_seen[i] = 1'b0;
            end
        end else begin
            cycle_q <= cycle_q + 32'd1;

            if (!flat && r_valid && slv_req_i.r_ready) begin
                r_first_q[r_sel] <= r_out.last;
                r_lock_q         <= !r_out.last;
                r_lock_sel_q     <= r_sel;
            end

            if (!flat && b_valid && slv_req_i.b_ready && !b_pass) begin
                b_wait_valid_q[b_wait_id] <= 1'b0;
            end
            if (!flat && mst_resp_i.b_valid && !(b_pass && slv_req_i.b_ready)) begin
                if (b_wait_valid_q[mst_resp_i.b.id]) begin
                    $fatal(1, "mem_latency_model: two writes with ID %0d under way", mst_resp_i.b.id);
                end
                b_wait_q[mst_resp_i.b.id]       <= mst_resp_i.b;
                b_wait_valid_q[mst_resp_i.b.id] <= 1'b1;
            end

            if (ar_hs) begin
                due = cycle_q;
                if (in_ram(slv_req_i.ar.addr)) begin
                    kind  = slv_req_i.ar.id[AXI_ID_WIDTH_MST-1] ? KIND_READ : KIND_INSTR;
                    level = access(kind == KIND_INSTR, slv_req_i.ar.addr);
                    due   = cycle_q + 32'(latency_of(level));
                    stat_q[kind][level] <= stat_q[kind][level] + 64'd1;
                    first_q[kind]       <= first_q[kind] + 64'(access_first);
                end
                rd_due_q[slv_req_i.ar.id] <= due;
            end

            if (aw_hs) begin
                due = cycle_q;
                if (in_ram(slv_req_i.aw.addr)) begin
                    level = access(1'b0, slv_req_i.aw.addr);
                    due   = cycle_q + 32'(latency_of(level));
                    stat_q[KIND_WRITE][level] <= stat_q[KIND_WRITE][level] + 64'd1;
                    first_q[KIND_WRITE]       <= first_q[KIND_WRITE] + 64'(access_first);
                end
                wr_due_q[slv_req_i.aw.id] <= due;
                if (slv_req_i.aw.atop[axi_pkg::ATOP_R_RESP]) begin
                    rd_due_q[slv_req_i.aw.id] <= due;
                end
            end
        end
    end
    /* verilator lint_on BLKSEQ */

    if (L2_WAYS > 256 || L3_WAYS > 256 || L2_SETS * L2_WAYS * MEM_LINE_SIZE != L2_SIZE ||
        L3_SETS * L3_WAYS * MEM_LINE_SIZE != L3_SIZE) begin : gen_bad_sizes
        $fatal(1, "L2_SIZE and L3_SIZE must be whole numbers of sets, of at most 256 ways");
    end

endmodule
