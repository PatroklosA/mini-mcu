// -----------------------------------------------------------------------------
// Author: Simone Machetti
// SPDX-License-Identifier: Apache-2.0
//
// Description:
//   Memory map and constants of top_mini_mcu. Each region has a base address
//   and a size in bytes; the crossbar and the APB splitter take their address
//   rules from here. The memory regions in the configuration of the core
//   (top_esa_core_pkg) must agree with this map, which top_mini_mcu checks at
//   elaboration.
//
//     DEBUG     debug memory of the debug module
//     BOOT_ROM  boot ROM, where the core starts after reset
//     CLINT     timer and software interrupt
//     PLIC      external interrupt controller
//     UART      serial port
//     RAM       program and data memory
//
//   BOOT_ADDR_RAM and BOOT_ADDR_DEBUG are the two entry points of the boot ROM,
//   selected by the boot-select pin: jump to the RAM, or wait for the debugger.
//   The masters and slaves are the ports of the crossbar. The UART is interrupt
//   source UART_IRQ of the PLIC, which numbers its sources from 1.
//
//   The last group is the memory hierarchy behind the L1 caches of the core,
//   which mem_latency_model models: the size in bytes and the number of ways of
//   the second-level (L2) and third-level (L3) memories, the size of a line of
//   both, and the latency of each level and of the main memory (DRAM) in clock
//   cycles, counted at the bus port of the CPU subsystem from the address of an
//   access to its first data or its response. mem_model_e names the models;
//   the testbench selects one per run.
// -----------------------------------------------------------------------------

`timescale 1 ns/1 ps

package top_mini_mcu_pkg;

    localparam logic [63:0] DEBUG_BASE    = 64'h0000_0000;
    localparam logic [63:0] DEBUG_SIZE    = 64'h0000_1000;
    localparam logic [63:0] BOOT_ROM_BASE = 64'h0001_0000;
    localparam logic [63:0] BOOT_ROM_SIZE = 64'h0000_1000;
    localparam logic [63:0] CLINT_BASE    = 64'h0200_0000;
    localparam logic [63:0] CLINT_SIZE    = 64'h000C_0000;
    localparam logic [63:0] PLIC_BASE     = 64'h0C00_0000;
    localparam logic [63:0] PLIC_SIZE     = 64'h0400_0000;
    localparam logic [63:0] UART_BASE     = 64'h1000_0000;
    localparam logic [63:0] UART_SIZE     = 64'h0000_1000;
    localparam logic [63:0] RAM_BASE      = 64'h8000_0000;
    localparam logic [63:0] RAM_SIZE      = 64'h0100_0000;

    localparam logic [63:0] BOOT_ADDR_RAM   = BOOT_ROM_BASE;
    localparam logic [63:0] BOOT_ADDR_DEBUG = BOOT_ROM_BASE + 64'h40;

    localparam int NUM_MASTERS  = 2;
    localparam int MASTER_CPU   = 0;
    localparam int MASTER_DEBUG = 1;

    localparam int NUM_SLAVES     = 4;
    localparam int SLAVE_DEBUG    = 0;
    localparam int SLAVE_BOOT_ROM = 1;
    localparam int SLAVE_APB      = 2;
    localparam int SLAVE_RAM      = 3;

    localparam int PLIC_NUM_SOURCES = 30;
    localparam int PLIC_NUM_TARGETS = 2;
    localparam int PLIC_MAX_PRIO    = 7;
    localparam int UART_IRQ         = 1;

    localparam logic [31:0] JTAG_IDCODE = 32'h0000_0001;

    localparam int L2_SIZE       = 512 * 1024;
    localparam int L2_WAYS       = 8;
    localparam int L3_SIZE       = 1024 * 1024;
    localparam int L3_WAYS       = 16;
    localparam int MEM_LINE_SIZE = 64;
    localparam int L2_LATENCY    = 10;
    localparam int L3_LATENCY    = 35;
    localparam int DRAM_LATENCY  = 100;

    // Whether an access pays the levels it searched through, or only the level
    // that answered it. A cache hierarchy is searched in order: L3 answers only
    // once L2 has been looked in and missed, so with MEM_LATENCY_CUMULATIVE an
    // L3 hit costs L2_LATENCY + L3_LATENCY and the DRAM costs all three. With
    // it clear, each level's latency is taken as the whole time the core waits,
    // the way a table of load-to-use latencies is usually read.
    // Scratchpads (MEM_MODEL_SPM) are addressed and not searched, so they pay
    // one level either way.
    localparam bit MEM_LATENCY_CUMULATIVE = 1'b1;

    typedef enum logic [1:0] {
        MEM_MODEL_FLAT,
        MEM_MODEL_CACHE,
        MEM_MODEL_WARM,
        MEM_MODEL_SPM
    } mem_model_e;

endpackage
