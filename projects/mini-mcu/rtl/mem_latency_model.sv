// -----------------------------------------------------------------------------
// Author: Patroklos Anagnostou
// SPDX-License-Identifier: Apache-2.0
//
// Description:
//   Latency model of the memory hierarchy behind the L1 caches of the core: a
//   second-level memory (L2), a third-level memory (L3) and the main memory
//   (DRAM). It sits on the AXI4 bus between the CPU subsystem and the
//   crossbar and holds no data: every access still reads and writes the RAM,
//   and the model only decides after how many clock cycles the answer goes
//   back to the core. It is for simulation only. The sizes and the latencies
//   are constants of top_mini_mcu_pkg, and MEM_MODE selects the mode:
//
//     flat   the bus is passed through unchanged; the accesses are counted.
//     cache  L2 and L3 are caches shared by instructions and data. An access
//            is answered by the first level that holds its line: L2, then L3,
//            then the DRAM. With MEM_LATENCY_CUMULATIVE it also pays the
//            levels it was looked for in, because they are searched in order.
//            Only the line numbers are kept, per set, with the order of their
//            last use. A line that is not in a level is put there, in place of
//            the line of its set unused for longest. Neither level is told
//            what the other drops.
//     warm   as cache, but the first access to a line takes the latency of
//            L2, as if the caches had held it before the run. Against cache,
//            it shows what the empty caches at the start cost.
//     spm    L2 and L3 are scratchpads that always hold what is asked of
//            them: a data access takes the latency of L2 and an instruction
//            fetch that of L3, whatever the address. A scratchpad is
//            addressed and not searched, so only its own latency is paid.
//
//   Only accesses to the RAM have a latency; those to the boot ROM, the debug
//   memory and the peripherals keep their timing. An access is an instruction
//   fetch when the top bit of its ID is 0: the cache subsystem of the core
//   sets it to 0 for the reads of the instruction cache and to 1 for all the
//   accesses of the data cache.
//
//   Timing: the first beat of a read is valid at the port of the core, and so
//   is the response of a write, <latency> cycles after the cycle of its
//   address handshake; a write that also answers with read data, as an atomic
//   one does, waits on both. The further beats of a read burst follow as the
//   bus gives them. The level is found with the address of the first beat.
//   Requests go to the bus at once, so the RAM is always up to date, and the
//   answers of the bus wait here until they are due. The moment an answer is
//   due is kept per AXI ID, so the caches of the core must not have two reads,
//   or two writes, with the same ID under way: the simulation stops if they
//   do.
//
//   Read data waits in two queues, one for instruction fetches and one for
//   data reads, each of R_FIFO_DEPTH beats, and leaves a queue in the order
//   the bus gave it. A burst that has started at the port of the core is not
//   interrupted by the other queue. When both queues have data that is due,
//   the data read goes first. Write responses go back as soon as each one is
//   due, the one with the lowest ID first.
//
//   stat_q counts the accesses to the RAM by kind (0 instruction read, 1 data
//   read, 2 data write) and by level (0 L2, 1 L3, 2 DRAM; all in 2 with flat),
//   and first_q, by kind, those that were the first to their line, for the
//   testbench to print. With cache the first accesses are part of the DRAM
//   count, with warm of the L2 count.
// -----------------------------------------------------------------------------

`timescale 1 ns/1 ps

module mem_latency_model
    import top_mini_mcu_pkg::*;
    import top_mini_mcu_bus_pkg::*;
(
    input  logic          clk_i,
    input  logic          rst_ni,
    input  axi_mst_req_t  cpu_req_i,
    output axi_mst_resp_t cpu_resp_o,
    output axi_mst_req_t  bus_req_o,
    input  axi_mst_resp_t bus_resp_i
);

    localparam bit FLAT   = MEM_MODE == MEM_MODE_FLAT;
    localparam bit WARM   = MEM_MODE == MEM_MODE_WARM;
    localparam bit CACHES = MEM_MODE == MEM_MODE_CACHE || WARM;
    localparam bit WALKED = CACHES && MEM_LATENCY_CUMULATIVE;

    localparam int NUM_IDS      = 2 ** AXI_ID_WIDTH_MST;
    localparam int R_FIFO_DEPTH = 32;

    localparam int NUM_KINDS  = 3;
    localparam int KIND_INSTR = 0;
    localparam int KIND_READ  = 1;
    localparam int KIND_WRITE = 2;

    localparam int NUM_LEVELS = 3;
    localparam int LEVEL_L2   = 0;
    localparam int LEVEL_L3   = 1;
    localparam int LEVEL_DRAM = 2;

    localparam int LATENCY [NUM_LEVELS] = '{
        L2_LATENCY,
        WALKED ? L2_LATENCY + L3_LATENCY : L3_LATENCY,
        WALKED ? L2_LATENCY + L3_LATENCY + DRAM_LATENCY : DRAM_LATENCY
    };

    localparam int OFFSET_WIDTH = $clog2(MEM_LINE_SIZE);
    localparam int LINE_WIDTH   = $clog2(RAM_SIZE) - OFFSET_WIDTH;
    localparam int L2_SETS      = L2_SIZE / (MEM_LINE_SIZE * L2_WAYS);
    localparam int L3_SETS      = L3_SIZE / (MEM_LINE_SIZE * L3_WAYS);
    localparam int L3_BASE      = L2_SETS * L2_WAYS;
    localparam int NUM_LINES    = L3_BASE + L3_SETS * L3_WAYS;

    typedef logic [LINE_WIDTH-1:0] line_t;
    typedef logic [          31:0] cycle_t;
    typedef logic [          63:0] count_t;

    logic ar_hs;
    logic aw_hs;
    logic r_hs;
    logic b_hs;

    /* verilator lint_off UNUSEDSIGNAL */
    logic       line_valid [   NUM_LINES];
    line_t      line_tag   [   NUM_LINES];
    logic [7:0] line_age   [   NUM_LINES];
    logic       line_seen  [2**LINE_WIDTH];
    /* verilator lint_on UNUSEDSIGNAL */

    cycle_t               cycle_q;
    cycle_t [NUM_IDS-1:0] rd_due_q;
    logic   [NUM_IDS-1:0] rd_open_q;
    logic   [NUM_IDS-1:0] rd_first_q;
    cycle_t [NUM_IDS-1:0] wr_due_q;
    logic   [NUM_IDS-1:0] wr_open_q;

    axi_mst_r_chan_t [1:0] r_head;
    logic            [1:0] r_full;
    logic            [1:0] r_empty;
    logic            [1:0] r_due;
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
    logic                          b_pass;
    logic                          b_valid;
    axi_mst_b_chan_t               b_out;

    count_t [NUM_KINDS-1:0][NUM_LEVELS-1:0] stat_q;
    count_t [NUM_KINDS-1:0]                 first_q;

    /* verilator lint_off UNUSEDSIGNAL */
    /* verilator lint_off BLKSEQ */
    function automatic logic reached(input cycle_t due);
        return (cycle_q - due) < 32'h8000_0000;
    endfunction

    function automatic logic in_ram(input axi_addr_t addr);
        return addr >= RAM_BASE && addr < RAM_BASE + RAM_SIZE;
    endfunction

    function automatic logic cache_access(input int base, input int sets, input int ways,
                                          input line_t line);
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

    function automatic int access(input logic instr, input axi_addr_t addr, output logic first);
        line_t line = line_t'((addr - RAM_BASE) >> OFFSET_WIDTH);
        first = 1'b0;
        if (FLAT) begin
            return LEVEL_DRAM;
        end
        if (!CACHES) begin
            return instr ? LEVEL_L3 : LEVEL_L2;
        end
        first           = !line_seen[line];
        line_seen[line] = 1'b1;
        if (cache_access(0, L2_SETS, L2_WAYS, line)) begin
            return LEVEL_L2;
        end
        if (cache_access(L3_BASE, L3_SETS, L3_WAYS, line)) begin
            return LEVEL_L3;
        end
        return WARM && first ? LEVEL_L2 : LEVEL_DRAM;
    endfunction
    /* verilator lint_on BLKSEQ */
    /* verilator lint_on UNUSEDSIGNAL */

    assign ar_hs = cpu_req_i.ar_valid && bus_resp_i.ar_ready;
    assign aw_hs = cpu_req_i.aw_valid && bus_resp_i.aw_ready;
    assign r_hs  = !FLAT && r_valid && cpu_req_i.r_ready;
    assign b_hs  = !FLAT && b_valid && cpu_req_i.b_ready;

    assign r_class = bus_resp_i.r.id[AXI_ID_WIDTH_MST-1];

    always_comb begin
        bus_req_o = cpu_req_i;
        if (!FLAT) begin
            bus_req_o.r_ready = !r_full[r_class];
            bus_req_o.b_ready = 1'b1;
        end
    end

    always_comb begin
        for (int c = 0; c < 2; c++) begin
            r_due[c] = !r_empty[c] &&
                       (!rd_first_q[r_head[c].id] || reached(rd_due_q[r_head[c].id]));
        end
    end

    assign r_sel   = r_lock_q ? r_lock_sel_q : r_due[1];
    assign r_valid = r_due[r_sel];
    assign r_out   = r_head[r_sel];

    always_comb begin
        b_wait_id = '0;
        for (int i = NUM_IDS - 1; i >= 0; i--) begin
            b_wait_due[i] = b_wait_valid_q[i] && reached(wr_due_q[i]);
            if (b_wait_due[i]) begin
                b_wait_id = axi_id_mst_t'(i);
            end
        end
    end

    assign b_pass  = b_wait_due == '0 && bus_resp_i.b_valid && reached(wr_due_q[bus_resp_i.b.id]);
    assign b_valid = b_wait_due != '0 || b_pass;
    assign b_out   = b_pass ? bus_resp_i.b : b_wait_q[b_wait_id];

    always_comb begin
        cpu_resp_o = bus_resp_i;
        if (!FLAT) begin
            cpu_resp_o.r       = r_out;
            cpu_resp_o.r_valid = r_valid;
            cpu_resp_o.b       = b_out;
            cpu_resp_o.b_valid = b_valid;
        end
    end

    /* verilator lint_off BLKSEQ */
    always_ff @(posedge clk_i or negedge rst_ni) begin
        int     kind;
        int     level;
        logic   first;
        cycle_t due;
        if (!rst_ni) begin
            cycle_q        <= '0;
            rd_due_q       <= '0;
            rd_open_q      <= '0;
            rd_first_q     <= '0;
            wr_due_q       <= '0;
            wr_open_q      <= '0;
            r_lock_q       <= 1'b0;
            r_lock_sel_q   <= 1'b0;
            b_wait_q       <= '0;
            b_wait_valid_q <= '0;
            stat_q         <= '0;
            first_q        <= '0;
            if (CACHES) begin
                for (int i = 0; i < NUM_LINES; i++) begin
                    line_valid[i] = 1'b0;
                    line_tag[i]   = '0;
                    line_age[i]   = 8'(i < L3_BASE ? i % L2_WAYS : (i - L3_BASE) % L3_WAYS);
                end
                for (int i = 0; i < 2 ** LINE_WIDTH; i++) begin
                    line_seen[i] = 1'b0;
                end
            end
        end else begin
            cycle_q <= cycle_q + 32'd1;

            if (r_hs) begin
                rd_first_q[r_out.id] <= 1'b0;
                rd_open_q[r_out.id]  <= !r_out.last;
                r_lock_q             <= !r_out.last;
                r_lock_sel_q         <= r_sel;
            end

            if (b_hs) begin
                wr_open_q[b_out.id] <= 1'b0;
                if (!b_pass) begin
                    b_wait_valid_q[b_wait_id] <= 1'b0;
                end
            end
            if (!FLAT && bus_resp_i.b_valid && !(b_pass && cpu_req_i.b_ready)) begin
                b_wait_q[bus_resp_i.b.id]       <= bus_resp_i.b;
                b_wait_valid_q[bus_resp_i.b.id] <= 1'b1;
            end

            if (ar_hs) begin
                due = cycle_q;
                if (in_ram(cpu_req_i.ar.addr)) begin
                    kind  = cpu_req_i.ar.id[AXI_ID_WIDTH_MST-1] ? KIND_READ : KIND_INSTR;
                    level = access(kind == KIND_INSTR, cpu_req_i.ar.addr, first);
                    due   = cycle_q + 32'(LATENCY[level]);
                    stat_q[kind][level] <= stat_q[kind][level] + 64'd1;
                    first_q[kind]       <= first_q[kind] + 64'(first);
                end
                if (!FLAT) begin
                    if (rd_open_q[cpu_req_i.ar.id] &&
                        !(r_hs && r_out.last && r_out.id == cpu_req_i.ar.id)) begin
                        $fatal(1, "mem_latency_model: two reads with ID %0d under way",
                               cpu_req_i.ar.id);
                    end
                    rd_due_q[cpu_req_i.ar.id]   <= due;
                    rd_open_q[cpu_req_i.ar.id]  <= 1'b1;
                    rd_first_q[cpu_req_i.ar.id] <= 1'b1;
                end
            end

            if (aw_hs) begin
                due = cycle_q;
                if (in_ram(cpu_req_i.aw.addr)) begin
                    level = access(1'b0, cpu_req_i.aw.addr, first);
                    due   = cycle_q + 32'(LATENCY[level]);
                    stat_q[KIND_WRITE][level] <= stat_q[KIND_WRITE][level] + 64'd1;
                    first_q[KIND_WRITE]       <= first_q[KIND_WRITE] + 64'(first);
                end
                if (!FLAT) begin
                    if (wr_open_q[cpu_req_i.aw.id] && !(b_hs && b_out.id == cpu_req_i.aw.id)) begin
                        $fatal(1, "mem_latency_model: two writes with ID %0d under way",
                               cpu_req_i.aw.id);
                    end
                    wr_due_q[cpu_req_i.aw.id]  <= due;
                    wr_open_q[cpu_req_i.aw.id] <= 1'b1;
                    if (cpu_req_i.aw.atop[axi_pkg::ATOP_R_RESP]) begin
                        rd_due_q[cpu_req_i.aw.id]   <= due;
                        rd_open_q[cpu_req_i.aw.id]  <= 1'b1;
                        rd_first_q[cpu_req_i.aw.id] <= 1'b1;
                    end
                end
            end
        end
    end
    /* verilator lint_on BLKSEQ */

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
            .data_i    (bus_resp_i.r),
            .push_i    (!FLAT && bus_resp_i.r_valid && r_class == 1'(c) && !r_full[c]),
            .data_o    (r_head[c]),
            .pop_i     (r_hs && r_sel == 1'(c))
        );
        /* verilator lint_on PINCONNECTEMPTY */
    end

    if (MEM_MODE_NUM < 0 || MEM_MODE_NUM > 3) begin : gen_bad_mode
        $fatal(1, "MEM_MODE must be 0 (flat), 1 (cache), 2 (warm) or 3 (spm)");
    end

    if (L2_WAYS > 256 || L3_WAYS > 256 || L2_SETS * L2_WAYS * MEM_LINE_SIZE != L2_SIZE ||
        L3_SETS * L3_WAYS * MEM_LINE_SIZE != L3_SIZE) begin : gen_bad_sizes
        $fatal(1, "L2_SIZE and L3_SIZE must be whole numbers of sets, of at most 256 ways");
    end

endmodule
