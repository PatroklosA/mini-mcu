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
//     DMA       registers of the DMA
//     RAM       program and data memory, in RAM_NUM_BANKS banks of
//               RAM_BANK_SIZE bytes: the first holds the code of a program,
//               the second its data, heap and stack
//
//   BOOT_ADDR_RAM and BOOT_ADDR_DEBUG are the two entry points of the boot ROM,
//   selected by the boot-select pin: jump to the RAM, or wait for the debugger.
//   The masters and slaves are the ports of the crossbar; each RAM bank is a
//   slave, the first at SLAVE_RAM. The UART and the DMA are the interrupt
//   sources UART_IRQ and DMA_IRQ of the PLIC, which numbers its sources from 1.
//
//   The DMA is optional: DMA_EN tells whether it is in the design. Without it
//   the crossbar has two masters and an access to the DMA region is answered
//   with a bus error; the region stays reserved in the memory map.
//
//   The memory model is optional too: MEM_MODEL_EN tells whether
//   mem_latency_model is in the design, between the CPU subsystem and the
//   crossbar, and MEM_MODE selects its mode. It models the memory hierarchy
//   behind the L1 caches of the core: the last group of constants gives the
//   size in bytes and the number of ways of the second-level (L2) and
//   third-level (L3) memories, the size of a line of both, and the latency of
//   each level and of the main memory (DRAM) in clock cycles, counted at the
//   bus port of the CPU subsystem from the address of an access to its first
//   data or its response. With MEM_LATENCY_CUMULATIVE an access to a cache
//   also pays the levels searched before the one that answers it, because a
//   cache hierarchy is searched in order: L3 costs L2_LATENCY + L3_LATENCY and
//   the DRAM all three. Without it, the latency of a level is the whole time
//   the core waits.
//
// Parameters:
//   DMA       - 0 (default) no DMA, 1 with the DMA
//   MEM_MODEL - 0 (default) no memory model, 1 with the memory model
//   MEM_MODE  - mode of the memory model: 0 (default) flat, 1 cache, 2 warm,
//               3 spm; see mem_latency_model
// -----------------------------------------------------------------------------

`ifndef DMA
`define DMA 0
`endif

`ifndef MEM_MODEL
`define MEM_MODEL 0
`endif

`ifndef MEM_MODE
`define MEM_MODE 0
`endif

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
    localparam logic [63:0] DMA_BASE      = 64'h1000_1000;
    localparam logic [63:0] DMA_SIZE      = 64'h0000_1000;
    localparam logic [63:0] RAM_BASE      = 64'h8000_0000;
    localparam logic [63:0] RAM_SIZE      = 64'h0100_0000;

    localparam int          RAM_NUM_BANKS = 2;
    localparam logic [63:0] RAM_BANK_SIZE = RAM_SIZE / 64'(RAM_NUM_BANKS);

    localparam logic [63:0] BOOT_ADDR_RAM   = BOOT_ROM_BASE;
    localparam logic [63:0] BOOT_ADDR_DEBUG = BOOT_ROM_BASE + 64'h40;

    localparam bit DMA_EN = `DMA;

    localparam int NUM_MASTERS  = DMA_EN ? 3 : 2;
    localparam int MASTER_CPU   = 0;
    localparam int MASTER_DEBUG = 1;
    localparam int MASTER_DMA   = 2;

    localparam int NUM_SLAVES     = 3 + RAM_NUM_BANKS;
    localparam int SLAVE_DEBUG    = 0;
    localparam int SLAVE_BOOT_ROM = 1;
    localparam int SLAVE_APB      = 2;
    localparam int SLAVE_RAM      = 3;

    localparam int PLIC_NUM_SOURCES = 30;
    localparam int PLIC_NUM_TARGETS = 2;
    localparam int PLIC_MAX_PRIO    = 7;
    localparam int UART_IRQ         = 1;
    localparam int DMA_IRQ          = 2;

    localparam logic [31:0] JTAG_IDCODE = 32'h0000_0001;

    typedef enum logic [1:0] {
        MEM_MODE_FLAT,
        MEM_MODE_CACHE,
        MEM_MODE_WARM,
        MEM_MODE_SPM
    } mem_mode_e;

    localparam bit        MEM_MODEL_EN = `MEM_MODEL;
    localparam int        MEM_MODE_NUM = `MEM_MODE;
    localparam mem_mode_e MEM_MODE     = mem_mode_e'(MEM_MODE_NUM);

    localparam int L2_SIZE                = 512 * 1024;
    localparam int L2_WAYS                = 8;
    localparam int L3_SIZE                = 1024 * 1024;
    localparam int L3_WAYS                = 16;
    localparam int MEM_LINE_SIZE          = 64;
    localparam int L2_LATENCY             = 10;
    localparam int L3_LATENCY             = 35;
    localparam int DRAM_LATENCY           = 100;
    localparam bit MEM_LATENCY_CUMULATIVE = 1'b1;

endpackage
