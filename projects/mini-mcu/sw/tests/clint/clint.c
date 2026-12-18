// -----------------------------------------------------------------------------
// Author: Simone Machetti
// SPDX-License-Identifier: Apache-2.0
//
// Description:
//   Test of the CLINT. The timer is switched off before its interrupt is
//   enabled, since it is active after reset. Then the timer interrupt is taken
//   once, at its time and not before, and the software interrupt is taken once.
//   Each handler removes the reason of its interrupt and returns to the
//   program. The exit code is the number of errors. The timer interrupt may be
//   late by LATE_TICKS, of 16 clock cycles each: its handler runs for the first
//   time, so its code comes from the main memory, at 145 cycles per line (L2,
//   L3 and the DRAM, searched in turn). Measured 24 ticks late.
// -----------------------------------------------------------------------------

#include <stdio.h>
#include "clint.h"
#include "trap.h"

#define TIMER_TICKS 50
#define LATE_TICKS  40
#define WAIT_TICKS  100

static volatile int      timer_count;
static volatile int      software_count;
static volatile uint64_t timer_time;

static void timer_handler(void)
{
    timer_time = clint_time();
    clint_timer_set(CLINT_TIMER_OFF);
    timer_count++;
}

static void software_handler(void)
{
    clint_software_set(0);
    software_count++;
}

static void wait(uint64_t ticks)
{
    uint64_t end = clint_time() + ticks;

    while (clint_time() < end);
}

int main(void)
{
    int      errors = 0;
    uint64_t target;

    clint_timer_set(CLINT_TIMER_OFF);
    irq_register(IRQ_TIMER, timer_handler);
    irq_register(IRQ_SOFTWARE, software_handler);
    irq_enable();
    wait(WAIT_TICKS);
    errors += (timer_count != 0) + (software_count != 0);

    target = clint_time() + TIMER_TICKS;
    clint_timer_set(target);
    wait(WAIT_TICKS);
    errors += (timer_count != 1) + (timer_time < target) + (timer_time > target + LATE_TICKS);

    clint_software_set(1);
    wait(WAIT_TICKS);
    errors += (software_count != 1) + (timer_count != 1);

    printf("clint: timer set for %lu, taken at %lu\n", (unsigned long)target, (unsigned long)timer_time);
    printf("clint: timer interrupts %d, software interrupts %d, errors %d\n", timer_count, software_count, errors);
    return errors;
}
