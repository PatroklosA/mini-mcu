// -----------------------------------------------------------------------------
// Author: Simone Machetti
// SPDX-License-Identifier: Apache-2.0
//
// Description:
//   Constants of the package top_mini_mcu_pkg, generated from
//   rtl/top_mini_mcu_pkg.sv by scripts/pkg2h.py (make sw-pkg). Do not edit by
//   hand.
// -----------------------------------------------------------------------------

#ifndef TOP_MINI_MCU_PKG_H
#define TOP_MINI_MCU_PKG_H

#define DEBUG_BASE             0x00000000
#define DEBUG_SIZE             0x00001000
#define BOOT_ROM_BASE          0x00010000
#define BOOT_ROM_SIZE          0x00001000
#define CLINT_BASE             0x02000000
#define CLINT_SIZE             0x000C0000
#define PLIC_BASE              0x0C000000
#define PLIC_SIZE              0x04000000
#define UART_BASE              0x10000000
#define UART_SIZE              0x00001000
#define DMA_BASE               0x10001000
#define DMA_SIZE               0x00001000
#define RAM_BASE               0x80000000
#define RAM_SIZE               0x01000000
#define RAM_NUM_BANKS          2
#define RAM_BANK_SIZE          0x00800000
#define BOOT_ADDR_RAM          0x00010000
#define BOOT_ADDR_DEBUG        0x00010040
#define MASTER_CPU             0
#define MASTER_DEBUG           1
#define MASTER_DMA             2
#define NUM_SLAVES             5
#define SLAVE_DEBUG            0
#define SLAVE_BOOT_ROM         1
#define SLAVE_APB              2
#define SLAVE_RAM              3
#define PLIC_NUM_SOURCES       30
#define PLIC_NUM_TARGETS       2
#define PLIC_MAX_PRIO          7
#define UART_IRQ               1
#define DMA_IRQ                2
#define JTAG_IDCODE            0x00000001
#define L2_SIZE                524288
#define L2_WAYS                8
#define L3_SIZE                1048576
#define L3_WAYS                16
#define MEM_LINE_SIZE          64
#define L2_LATENCY             10
#define L3_LATENCY             35
#define DRAM_LATENCY           100
#define MEM_LATENCY_CUMULATIVE 1

#endif
