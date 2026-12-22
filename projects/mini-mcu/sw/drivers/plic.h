// -----------------------------------------------------------------------------
// Author: Simone Machetti
// SPDX-License-Identifier: Apache-2.0
//
// Description:
//   Driver of the PLIC of top_mini_mcu, which gathers the interrupts of the
//   peripherals into the external interrupt of the core (IRQ_EXTERNAL). The
//   sources are numbered from 1 (UART_IRQ is the UART) and each has a priority
//   from 1 to PLIC_MAX_PRIO; a source interrupts when its priority is above the
//   threshold. On an external interrupt the driver claims the source, calls its
//   handler and tells the PLIC it is done. The handler must remove the reason
//   of the interrupt in the peripheral.
//
//     plic_init       threshold 0 and the external interrupt of the core taken
//     plic_enable     priority and handler of a source, and the source enabled;
//                     an interrupt the source raised and withdrew before is
//                     dropped, since the PLIC would otherwise still deliver it
//     plic_disable    a source disabled
//     plic_threshold  priority a source must exceed to interrupt
//     plic_pending    sources waiting to be served, one bit per source
// -----------------------------------------------------------------------------

#ifndef PLIC_H
#define PLIC_H

#include <stdint.h>
#include "trap.h"

void     plic_init(void);
void     plic_enable(unsigned source, unsigned priority, irq_handler_t handler);
void     plic_disable(unsigned source);
void     plic_threshold(unsigned threshold);
uint32_t plic_pending(void);

#endif
