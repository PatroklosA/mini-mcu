// -----------------------------------------------------------------------------
// Author: Simone Machetti
// SPDX-License-Identifier: Apache-2.0
//
// Description:
//   Testbench for top_mini_mcu: runs a bare-metal program built by the flow.
//   The plusargs SW_BUILD_DIR and SW give the folder of the built images and
//   the name of the program. While the reset is active, boot_rom.bin is written
//   into the boot ROM and, unless PRELOAD is 0, <SW>.bin into the initial
//   contents of the RAM, both packed into 64-bit words. With BOOT_SELECT the
//   core does not start the program: it waits in the boot ROM for a debugger,
//   which starts the preloaded program or, with an empty RAM, loads it first. A
//   UART receiver prints every character the program sends, at 32 clock cycles
//   per bit. The run ends when the program writes tohost, the last 16 bytes of
//   the RAM: bit 0 is set and the bits above are the exit code, 0 for a pass.
//   It ends with a fatal error on any other exit code, or when the program has
//   not ended after MAX_CYCLES clock cycles. The plusarg MEM_MODEL selects the
//   model of the memory hierarchy behind the L1 caches (mem_latency_model):
//   cache (the default), warm, spm or flat. Before the verdict, the testbench
//   prints the model and how many accesses each level of the hierarchy
//   answered: the instruction reads, the data reads and the data writes that
//   the L1 caches sent to the RAM, and how many of them were the first to
//   their line. The real-time clock of the CLINT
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

    logic        clk_i;
    logic        rst_ni;
    logic        rtc_i;
    logic        uart_tx;
    logic [ 7:0] uart_char;
    logic        tohost_valid;
    logic [30:0] exit_code;

    string sw_build_dir;
    string sw;
    string mem_model;
    int    fd;
    int    c;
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

    assign tohost_valid = dut.memory_subsystem_i.ram_req && dut.memory_subsystem_i.ram_we &&
                          (dut.memory_subsystem_i.ram_addr == TOHOST_ADDR);
    assign exit_code    = dut.memory_subsystem_i.ram_wdata[31:1];

    initial clk_i = 1'b0;
    always #(CLK_HALF) clk_i = ~clk_i;

    initial rtc_i = 1'b0;
    always #(RTC_HALF) rtc_i = ~rtc_i;

    function automatic int open_image(input string name);
        int image = $fopen({sw_build_dir, "/", name, ".bin"}, "rb");
        if (image == 0) begin
            $error("cannot open %s/%s.bin", sw_build_dir, name);
            $fatal;
        end
        return image;
    endfunction

    // One line per kind of access, in the order of stat_q of mem_latency_model.
    function automatic void print_mem_stats();
        string kinds [3] = '{"instruction reads", "data reads", "data writes"};
        case (mem_model)
            "flat":  $display("\ntop_mini_mcu: memory model flat (no latency added)");
            "cache": $display("\ntop_mini_mcu: memory model cache (L2 %0d, L3 %0d, DRAM %0d cycles)",
                              L2_LATENCY,
                              MEM_LATENCY_CUMULATIVE ? L2_LATENCY + L3_LATENCY : L3_LATENCY,
                              MEM_LATENCY_CUMULATIVE ? L2_LATENCY + L3_LATENCY + DRAM_LATENCY : DRAM_LATENCY);
            "warm":  $display("\ntop_mini_mcu: memory model warm (L2 %0d, L3 %0d, DRAM %0d cycles, first use of a line in L2)",
                              L2_LATENCY,
                              MEM_LATENCY_CUMULATIVE ? L2_LATENCY + L3_LATENCY : L3_LATENCY,
                              MEM_LATENCY_CUMULATIVE ? L2_LATENCY + L3_LATENCY + DRAM_LATENCY : DRAM_LATENCY);
            default: $display("\ntop_mini_mcu: memory model spm (data in L2 %0d, instructions in L3 %0d cycles)",
                              L2_LATENCY, L3_LATENCY);
        endcase
        for (int k = 0; k < 3; k++) begin
            if (mem_model == "flat") begin
                $display("top_mini_mcu: %-17s RAM %0d", kinds[k], dut.mem_latency_model_i.stat_q[k][2]);
            end else if (mem_model == "spm") begin
                $display("top_mini_mcu: %-17s L2 %0d, L3 %0d", kinds[k],
                         dut.mem_latency_model_i.stat_q[k][0], dut.mem_latency_model_i.stat_q[k][1]);
            end else begin
                $display("top_mini_mcu: %-17s L2 %0d, L3 %0d, DRAM %0d, first use of a line %0d", kinds[k],
                         dut.mem_latency_model_i.stat_q[k][0], dut.mem_latency_model_i.stat_q[k][1],
                         dut.mem_latency_model_i.stat_q[k][2], dut.mem_latency_model_i.first_q[k]);
            end
        end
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
        if (!$value$plusargs("MEM_MODEL=%s", mem_model)) begin
            mem_model = "cache";
        end
        case (mem_model)
            "flat":  dut.mem_model = MEM_MODEL_FLAT;
            "cache": dut.mem_model = MEM_MODEL_CACHE;
            "warm":  dut.mem_model = MEM_MODEL_WARM;
            "spm":   dut.mem_model = MEM_MODEL_SPM;
            default: begin
                $error("unknown MEM_MODEL %s: flat, cache, warm or spm", mem_model);
                $fatal;
            end
        endcase
        $display("\nStarting top_mini_mcu verification (program %s)...\n", sw);
`ifdef VCD
        $dumpfile("activity.vcd");
        $dumpvars(0, dut.cpu_subsystem_i.top_esa_core_i);
`endif

        rst_ni = 1'b0;
        @(posedge clk_i);

        fd = open_image("boot_rom");
        c  = $fgetc(fd);
        for (int i = 0; c >= 0; i++) begin
            dut.memory_subsystem_i.boot_rom_i.mem[i/8][8*(i%8) +: 8] = c[7:0];
            c = $fgetc(fd);
        end
        $fclose(fd);

        if (PRELOAD) begin
            fd = open_image(sw);
            c  = $fgetc(fd);
            for (int i = 0; c >= 0; i++) begin
                dut.memory_subsystem_i.ram_i.init_val[i/8][8*(i%8) +: 8] = c[7:0];
                c = $fgetc(fd);
            end
            $fclose(fd);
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
        print_mem_stats();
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
