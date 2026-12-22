// -----------------------------------------------------------------------------
// Author: Simone Machetti
// SPDX-License-Identifier: Apache-2.0
//
// Description:
//   Testbench for top_mini_mcu: runs a bare-metal program built by the flow.
//   The plusargs SW_BUILD_DIR and SW give the folder of the built programs and
//   the name of the program. While the reset is active, the testbench reads
//   boot_rom.elf and, unless PRELOAD is 0, <SW>.elf, and writes every loadable
//   segment into the memory its address falls in: the boot ROM or one of the
//   RAM banks, the code of a program in the first and its data in the second.
//   Both 32-bit and 64-bit ELF files are read. With BOOT_SELECT the
//   core does not start the program: it waits in the boot ROM for a debugger,
//   which starts the preloaded program or, with an empty RAM, loads it first. A
//   UART receiver prints every character the program sends, at 32 clock cycles
//   per bit. The run ends when the program writes tohost, the last 16 bytes of
//   the RAM: bit 0 is set and the bits above are the exit code, 0 for a pass.
//   It ends with a fatal error on any other exit code, or when the program has
//   not ended after MAX_CYCLES clock cycles. With the memory model (MEM_MODEL),
//   a run that passes first prints the mode of the model and how many accesses
//   each level of the memory hierarchy answered: the instruction reads, the
//   data reads and the data writes that the L1 caches sent to the RAM, and how
//   many of them were the first to their line. The real-time clock of the CLINT
//   ticks every 16 clock cycles. The JTAG port of the system is the port of the
//   testbench: the C++ top (tb_top_mini_mcu.cpp) drives it, from a debugger or
//   idle. Dumps activity.vcd, limited to the pipeline, when compiled with VCD.
//   When compiled with RVFI_ENABLE it writes trace.log, one line per executed
//   instruction in the format of the commit log of Spike: privilege mode,
//   address, instruction, then the register written with its value and the
//   address of a memory access, followed by the data for a store. A load
//   reserved is shown as a read and a store conditional that fails has no
//   access. An instruction that traps is not in the trace, except ecall. The
//   DUT instance is named dut.
//
// Parameters:
//   MAX_CYCLES  - clock cycles after which the run is stopped as failed; 0 for
//                 no limit
//   BOOT_SELECT - boot ROM entry: 0 jumps to the program in the RAM, 1 waits
//                 for the debugger
//   PRELOAD     - 1 writes the program into the RAM, 0 leaves the RAM empty
// -----------------------------------------------------------------------------

`timescale 1 ns/1 ps

`include "rvfi_types.svh"

`ifndef CLK_PERIOD_NS
`define CLK_PERIOD_NS 10
`endif

/* verilator lint_off UNUSEDSIGNAL */
/* verilator lint_off PINCONNECTEMPTY */

module tb_top_mini_mcu
    import top_mini_mcu_pkg::*;
#(
    parameter int MAX_CYCLES  = 1000000,
    parameter bit BOOT_SELECT = 1'b0,
    parameter bit PRELOAD     = 1'b1
)(
    input  logic jtag_tck_i,
    input  logic jtag_tms_i,
    input  logic jtag_tdi_i,
    output logic jtag_tdo_o
);

    localparam real CLK_PERIOD = `CLK_PERIOD_NS;
    localparam real CLK_HALF   = CLK_PERIOD / 2.0;
    localparam real RTC_HALF   = CLK_PERIOD * 8.0;

    localparam int          RESET_CYCLES    = 8;
    localparam int          UART_BIT_CYCLES = 32;
    localparam logic [63:0] TOHOST_ADDR     = RAM_BASE + RAM_SIZE - 64'd16;
    localparam int          TOHOST_BANK     = RAM_NUM_BANKS - 1;

    logic        clk_i;
    logic        rst_ni;
    logic        rtc_i;
    logic        uart_tx;
    logic [ 7:0] uart_char;
    logic        tohost_valid;
    logic [30:0] exit_code;

    logic [2:0][2:0][63:0] mem_stat;
    logic [2:0][63:0]      mem_first;

    string sw_build_dir;
    string sw;
    int    cycles;

    top_mini_mcu dut (
        .clk_i        (clk_i),
        .rst_ni       (rst_ni),
        .boot_select_i(BOOT_SELECT),
        .rtc_i        (rtc_i),
        .jtag_tck_i   (jtag_tck_i),
        .jtag_tms_i   (jtag_tms_i),
        .jtag_trst_ni (rst_ni),
        .jtag_tdi_i   (jtag_tdi_i),
        .jtag_tdo_o   (jtag_tdo_o),
        .uart_rx_i    (1'b1),
        .uart_tx_o    (uart_tx)
    );

    assign tohost_valid = dut.memory_subsystem_i.ram_req[TOHOST_BANK] &&
                          dut.memory_subsystem_i.ram_we[TOHOST_BANK] &&
                          (dut.memory_subsystem_i.ram_addr[TOHOST_BANK] == TOHOST_ADDR);
    assign exit_code    = dut.memory_subsystem_i.ram_wdata[TOHOST_BANK][31:1];

    if (MEM_MODEL_EN) begin : gen_mem_stats
        assign mem_stat  = dut.gen_mem_model.mem_latency_model_i.stat_q;
        assign mem_first = dut.gen_mem_model.mem_latency_model_i.first_q;
    end else begin : gen_no_mem_stats
        assign mem_stat  = '0;
        assign mem_first = '0;
    end

    initial clk_i = 1'b0;
    always #(CLK_HALF) clk_i = ~clk_i;

    initial rtc_i = 1'b0;
    always #(RTC_HALF) rtc_i = ~rtc_i;

    function automatic string count(input logic [63:0] value, input int width);
        string text = $sformatf("%0d", value);
        while (text.len() < width) begin
            text = {" ", text};
        end
        return text;
    endfunction

    function automatic void print_mem_stats();
        string kinds [3] = '{"Instruction reads", "Data reads", "Data writes"};
        bit    walked    = MEM_LATENCY_CUMULATIVE && MEM_MODE != MEM_MODE_SPM;
        int    l3_wait   = walked ? L2_LATENCY + L3_LATENCY : L3_LATENCY;
        int    dram_wait = walked ? L2_LATENCY + L3_LATENCY + DRAM_LATENCY : DRAM_LATENCY;
        case (MEM_MODE)
            MEM_MODE_FLAT: begin
                $display("\nMemory model: flat (no latency)\n");
                $display("%17s %7s", "", "RAM");
            end
            MEM_MODE_CACHE: begin
                $display("\nMemory model: cache (L2 %0d, L3 %0d, DRAM %0d cycles)\n",
                         L2_LATENCY, l3_wait, dram_wait);
                $display("%17s %7s %7s %7s %11s", "", "L2", "L3", "DRAM", "First use");
            end
            MEM_MODE_WARM: begin
                $display("\nMemory model: warm (L2 %0d, L3 %0d, DRAM %0d cycles, first use L2)\n",
                         L2_LATENCY, l3_wait, dram_wait);
                $display("%17s %7s %7s %7s %11s", "", "L2", "L3", "DRAM", "First use");
            end
            default: begin
                $display("\nMemory model: spm (data in L2 %0d, instructions in L3 %0d cycles)\n",
                         L2_LATENCY, L3_LATENCY);
                $display("%17s %7s %7s", "", "L2", "L3");
            end
        endcase
        for (int k = 0; k < 3; k++) begin
            string l2    = count(mem_stat[k][0], 7);
            string l3    = count(mem_stat[k][1], 7);
            string dram  = count(mem_stat[k][2], 7);
            string first = count(mem_first[k], 11);
            case (MEM_MODE)
                MEM_MODE_FLAT: $display("%-17s %s", kinds[k], dram);
                MEM_MODE_SPM:  $display("%-17s %s %s", kinds[k], l2, l3);
                default:       $display("%-17s %s %s %s %s", kinds[k], l2, l3, dram, first);
            endcase
        end
    endfunction

    function automatic longint elf_field(input int file, input longint offset, input int size);
        longint value = 0;
        void'($fseek(file, int'(offset), 0));
        for (int i = 0; i < size; i++) begin
            value |= {56'b0, 8'($fgetc(file))} << (8 * i);
        end
        return value;
    endfunction

    function automatic void write_byte(input logic [63:0] addr, input logic [7:0] data);
        int index;
        int shift;
        if (addr >= BOOT_ROM_BASE && addr < BOOT_ROM_BASE + BOOT_ROM_SIZE) begin
            index = int'((addr - BOOT_ROM_BASE) / 8);
            shift = int'(8 * (addr % 8));
            dut.memory_subsystem_i.boot_rom_i.mem[index][shift +: 8] = data;
        end else if (addr >= RAM_BASE && addr < RAM_BASE + RAM_BANK_SIZE) begin
            index = int'((addr - RAM_BASE) / 8);
            shift = int'(8 * (addr % 8));
            dut.memory_subsystem_i.gen_ram_bank[0].ram_i.init_val[index][shift +: 8] = data;
        end else if (addr >= RAM_BASE + RAM_BANK_SIZE && addr < RAM_BASE + RAM_SIZE) begin
            index = int'((addr - RAM_BASE - RAM_BANK_SIZE) / 8);
            shift = int'(8 * (addr % 8));
            dut.memory_subsystem_i.gen_ram_bank[1].ram_i.init_val[index][shift +: 8] = data;
        end else begin
            $error("address 0x%h of the program is in no memory", addr);
            $fatal;
        end
    endfunction

    function automatic void load_elf(input string name);
        int     file = $fopen({sw_build_dir, "/", name, ".elf"}, "rb");
        bit     wide;
        longint headers;
        longint entry_size;
        longint entries;
        longint entry;
        longint offset;
        longint addr;
        longint size;
        if (file == 0) begin
            $error("cannot open %s/%s.elf", sw_build_dir, name);
            $fatal;
        end
        wide       = elf_field(file, 4, 1) == 2;
        headers    = elf_field(file, wide ? 32 : 28, wide ? 8 : 4);
        entry_size = elf_field(file, wide ? 54 : 42, 2);
        entries    = elf_field(file, wide ? 56 : 44, 2);
        for (longint i = 0; i < entries; i++) begin
            entry = headers + i * entry_size;
            if (elf_field(file, entry, 4) == 1) begin
                offset = elf_field(file, entry + (wide ?  8 :  4), wide ? 8 : 4);
                addr   = elf_field(file, entry + (wide ? 24 : 12), wide ? 8 : 4);
                size   = elf_field(file, entry + (wide ? 32 : 16), wide ? 8 : 4);
                void'($fseek(file, int'(offset), 0));
                for (longint j = 0; j < size; j++) begin
                    write_byte(addr + j, 8'($fgetc(file)));
                end
            end
        end
        $fclose(file);
    endfunction

    initial begin
        forever begin
            @(negedge uart_tx);
            repeat (UART_BIT_CYCLES + UART_BIT_CYCLES / 2) @(posedge clk_i);
            for (int i = 0; i < 8; i++) begin
                uart_char[i] = uart_tx;
                repeat (UART_BIT_CYCLES) @(posedge clk_i);
            end
            $write("%c", uart_char);
            if (uart_char == "\n") begin
                $fflush();
            end
        end
    end

    initial begin
        if (!$value$plusargs("SW_BUILD_DIR=%s", sw_build_dir) || !$value$plusargs("SW=%s", sw)) begin
            $error("no program: set SW_DIR");
            $fatal;
        end
        $display("\nStarting top_mini_mcu verification (program %s)...\n", sw);
`ifdef VCD
        $dumpfile("activity.vcd");
        $dumpvars(0, dut.cpu_subsystem_i.top_esa_core_i);
`endif

        rst_ni = 1'b0;
        @(posedge clk_i);

        load_elf("boot_rom");
        if (PRELOAD) begin
            load_elf(sw);
        end

        repeat (RESET_CYCLES) @(posedge clk_i);
        rst_ni = 1'b1;

        for (cycles = 0; (MAX_CYCLES == 0 || cycles < MAX_CYCLES) && !tohost_valid; cycles++) begin
            @(posedge clk_i);
        end

`ifdef VCD
        $dumpoff;
`endif
        if (!tohost_valid) begin
            $error("top_mini_mcu: program %s did not end in %0d cycles", sw, MAX_CYCLES);
            $fatal;
        end
        if (exit_code != '0) begin
            $error("top_mini_mcu: program %s FAILED with exit code %0d", sw, exit_code);
            $fatal;
        end
        if (MEM_MODEL_EN) begin
            print_mem_stats();
        end
        $display("\ntop_mini_mcu: program %s PASSED in %0d cycles!\n", sw, cycles);
        $finish;
    end

`ifdef RVFI_ENABLE
    import top_esa_core_types_pkg::*;

    typedef `RVFI_INSTR_T(CVA6Cfg)                rvfi_instr_t;
    typedef `RVFI_CSR_ELMT_T(CVA6Cfg)             rvfi_csr_elmt_t;
    typedef `RVFI_CSR_T(CVA6Cfg, rvfi_csr_elmt_t) rvfi_csr_t;
    typedef `RVFI_TO_ITI_T(CVA6Cfg)               rvfi_to_iti_t;

    rvfi_instr_t [CVA6Cfg.NrCommitPorts-1:0] rvfi_instr;

    int    trace_fd;
    string rd;
    bit    lr;
    bit    sc_fail;

    cva6_rvfi #(
        .CVA6Cfg            (CVA6Cfg),
        .rvfi_instr_t       (rvfi_instr_t),
        .rvfi_csr_t         (rvfi_csr_t),
        .rvfi_probes_instr_t(rvfi_probes_instr_t),
        .rvfi_probes_csr_t  (rvfi_probes_csr_t),
        .rvfi_probes_t      (rvfi_probes_t),
        .rvfi_to_iti_t      (rvfi_to_iti_t)
    ) rvfi_i (
        .clk_i        (clk_i),
        .rst_ni       (rst_ni),
        .rvfi_probes_i(dut.cpu_subsystem_i.top_esa_core_i.rvfi_probes_o),
        .rvfi_instr_o (rvfi_instr),
        .rvfi_to_iti_o(),
        .rvfi_csr_o   ()
    );

    function automatic bit is_fp_rd(input logic [31:0] insn);
        if (insn[1:0] != 2'b11) begin
            return CVA6Cfg.FpPresent && insn[0] == 1'b0 &&
                   (insn[15:13] == 3'b001 || (insn[15:13] == 3'b011 && CVA6Cfg.XLEN == 32));
        end
        case (insn[6:0])
            7'b0000111, 7'b1000011, 7'b1000111, 7'b1001011, 7'b1001111: return 1'b1;
            7'b1010011: return !(insn[31:27] inside {5'b10100, 5'b11000, 5'b11100});
            default:    return 1'b0;
        endcase
    endfunction

    function automatic bit is_atomic(input logic [31:0] insn, input logic [4:0] funct5);
        return insn[6:0] == 7'b0101111 && insn[31:27] == funct5;
    endfunction

    initial begin
        trace_fd = $fopen("trace.log", "w");
        forever begin
            @(posedge clk_i);
            for (int i = 0; i < CVA6Cfg.NrCommitPorts; i++) begin
                if (rst_ni && rvfi_instr[i].valid) begin
                    $fwrite(trace_fd, "core   0: %0d 0x%h ", rvfi_instr[i].mode, rvfi_instr[i].pc_rdata);
                    if (rvfi_instr[i].insn[1:0] != 2'b11) begin
                        $fwrite(trace_fd, "(0x%h)", rvfi_instr[i].insn[15:0]);
                    end else begin
                        $fwrite(trace_fd, "(0x%h)", rvfi_instr[i].insn);
                    end
                    if (is_fp_rd(rvfi_instr[i].insn) || rvfi_instr[i].rd_addr != '0) begin
                        rd = $sformatf("%s%0d", is_fp_rd(rvfi_instr[i].insn) ? "f" : "x", rvfi_instr[i].rd_addr);
                        if (rvfi_instr[i].rd_addr < 10) begin
                            rd = {rd, " "};
                        end
                        $fwrite(trace_fd, " %s 0x%h", rd, rvfi_instr[i].rd_wdata);
                    end
                    lr      = is_atomic(rvfi_instr[i].insn, 5'b00010);
                    sc_fail = is_atomic(rvfi_instr[i].insn, 5'b00011) && rvfi_instr[i].rd_wdata != '0;
                    if (!sc_fail && (rvfi_instr[i].mem_rmask != '0 || rvfi_instr[i].mem_wmask != '0)) begin
                        $fwrite(trace_fd, " mem 0x%h", rvfi_instr[i].mem_addr[CVA6Cfg.XLEN-1:0]);
                    end
                    case (lr || sc_fail ? 0 : $countones(rvfi_instr[i].mem_wmask))
                        0:       ;
                        1:       $fwrite(trace_fd, " 0x%h", rvfi_instr[i].mem_wdata[ 7:0]);
                        2:       $fwrite(trace_fd, " 0x%h", rvfi_instr[i].mem_wdata[15:0]);
                        4:       $fwrite(trace_fd, " 0x%h", rvfi_instr[i].mem_wdata[31:0]);
                        default: $fwrite(trace_fd, " 0x%h", rvfi_instr[i].mem_wdata);
                    endcase
                    $fwrite(trace_fd, "\n");
                end
            end
        end
    end
`endif

endmodule
