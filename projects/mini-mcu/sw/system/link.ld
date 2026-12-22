/* -----------------------------------------------------------------------------
 * Author: Simone Machetti
 * SPDX-License-Identifier: Apache-2.0
 *
 * Description:
 *   Linker script of a bare-metal program for top_mini_mcu. The RAM has two
 *   banks, whose base and size come from the memory map (top_mini_mcu_pkg.h,
 *   generated from the hardware package); the flow runs the C preprocessor on
 *   this file. The first bank holds the code: the startup code is first, so
 *   the program starts with _start, where the boot ROM jumps. The second bank
 *   holds the constants, the data, the heap, which follows them and grows up,
 *   and the stack, which starts at the top and grows down. tohost is the last
 *   16 bytes of the RAM: the testbench ends the run when the program writes
 *   there.
 * -------------------------------------------------------------------------- */

#include "top_mini_mcu_pkg.h"

OUTPUT_ARCH(riscv)
ENTRY(_start)

MEMORY
{
    code (rwx) : ORIGIN = RAM_BASE,                 LENGTH = RAM_BANK_SIZE
    data (rw)  : ORIGIN = RAM_BASE + RAM_BANK_SIZE, LENGTH = RAM_BANK_SIZE
}

SECTIONS
{
    .text : {
        KEEP(*(.text.init))
        *(.text .text.*)
    } > code

    .rodata : ALIGN(8) {
        *(.rodata .rodata.*)
        *(.srodata .srodata.*)
    } > data

    .data : ALIGN(8) {
        *(.data .data.*)
        __global_pointer$ = . + 0x800;
        *(.sdata .sdata.*)
    } > data

    .bss (NOLOAD) : ALIGN(8) {
        _bss_start = .;
        *(.sbss .sbss.*)
        *(.bss .bss.*)
        *(COMMON)
        . = ALIGN(8);
        _bss_end = .;
    } > data

    _heap_start = _bss_end;
    tohost      = ORIGIN(data) + LENGTH(data) - 16;
    _stack_top  = tohost;
}
