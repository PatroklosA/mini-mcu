// -----------------------------------------------------------------------------
// Author: Simone Machetti
// SPDX-License-Identifier: Apache-2.0
//
// Description:
//   Test of the DMA, for a system built with DMA=1. Blocks of several lengths,
//   down to none, are copied between aligned and unaligned addresses, one of
//   them across a page boundary, and checked byte by byte, together with the
//   bytes around the destination, which must not change. The destination is
//   read before each copy, so the check also tells whether the program sees
//   the new contents through its data cache. Then two copies are started one
//   after the other, to use the queue, and a last one is completed by the
//   interrupt. The exit code is the number of errors.
// -----------------------------------------------------------------------------

#include <stdio.h>
#include <stdint.h>
#include "top_mini_mcu_pkg.h"
#include "dma.h"
#include "plic.h"

#define SIZE     8192
#define PAGE     4096
#define GUARD    8
#define LONG     512
#define SHORT    100
#define PRIORITY 1
#define TIMEOUT  100000

static uint8_t src[SIZE] __attribute__((aligned(PAGE)));
static uint8_t dst[SIZE] __attribute__((aligned(PAGE)));

static volatile int      interrupts;
static volatile uint32_t completed;
static volatile uint8_t  sink;

static const struct {
    unsigned src;
    unsigned dst;
    unsigned length;
} copies[] = {
    {0,        GUARD,     256},
    {0,        GUARD,     1},
    {1,        GUARD,     13},
    {0,        GUARD + 3, 64},
    {5,        GUARD + 7, 300},
    {PAGE - 5, PAGE - 9,  100},
    {0,        GUARD,     0},
};

static void dma_handler(void)
{
    completed = dma_done();
    interrupts++;
}

static void prepare(unsigned from, unsigned to, unsigned length, uint8_t seed)
{
    for (unsigned i = 0; i < length; i++) {
        src[from + i] = (uint8_t)(seed + 7 * i);
    }
    for (unsigned i = 0; i < length + 2 * GUARD; i++) {
        dst[to - GUARD + i] = (uint8_t)~(seed + i);
    }
    for (unsigned i = 0; i < length + 2 * GUARD; i++) {
        sink = dst[to - GUARD + i];
    }
}

static int check(unsigned from, unsigned to, unsigned length, uint8_t seed)
{
    int errors = 0;

    for (unsigned i = 0; i < length; i++) {
        errors += dst[to + i] != src[from + i];
    }
    for (unsigned i = 0; i < GUARD; i++) {
        errors += dst[to - GUARD + i] != (uint8_t)~(seed + i);
        errors += dst[to + length + i] != (uint8_t)~(seed + GUARD + length + i);
    }
    return errors;
}

int main(void)
{
    int      errors = 0;
    unsigned count  = sizeof(copies) / sizeof(copies[0]);
    uint32_t first;
    uint32_t second;

    for (unsigned i = 0; i < count; i++) {
        prepare(copies[i].src, copies[i].dst, copies[i].length, (uint8_t)(i + 1));
        dma_wait(dma_copy(&dst[copies[i].dst], &src[copies[i].src], copies[i].length));
        errors += check(copies[i].src, copies[i].dst, copies[i].length, (uint8_t)(i + 1));
    }
    errors += dma_busy();

    prepare(0, GUARD, LONG, 0x40);
    prepare(PAGE, PAGE + GUARD, SHORT, 0x50);
    first  = dma_copy(&dst[GUARD], &src[0], LONG);
    second = dma_copy(&dst[PAGE + GUARD], &src[PAGE], SHORT);
    dma_wait(second);
    errors += (second != first + 1) + (dma_done() != second);
    errors += check(0, GUARD, LONG, 0x40) + check(PAGE, PAGE + GUARD, SHORT, 0x50);

    plic_init();
    plic_enable(DMA_IRQ, PRIORITY, dma_handler);
    irq_enable();
    prepare(3, GUARD + 1, 200, 0x60);
    first = dma_copy(&dst[GUARD + 1], &src[3], 200);
    for (volatile int i = 0; i < TIMEOUT && interrupts == 0; i++);
    errors += (interrupts != 1) + (completed != first);
    errors += (plic_pending() & (1U << DMA_IRQ)) != 0;
    errors += check(3, GUARD + 1, 200, 0x60);

    printf("dma: copies %u, interrupts %d, errors %d\n", count + 3, interrupts, errors);
    return errors;
}
