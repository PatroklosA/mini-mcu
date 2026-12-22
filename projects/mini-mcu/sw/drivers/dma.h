// -----------------------------------------------------------------------------
// Author: Simone Machetti
// SPDX-License-Identifier: Apache-2.0
//
// Description:
//   Driver of the DMA of top_mini_mcu, which copies a block of memory on its
//   own, at any alignment, while the program goes on. The DMA is in the design
//   only when it is built with DMA=1; without it these functions end in a bus
//   error. Its interrupt is source DMA_IRQ of the PLIC: it rises when a copy
//   completes and dma_done removes it.
//
//   The DMA reads and writes the memory behind the data cache of the core. The
//   driver executes a fence before a copy starts, so that what the program has
//   written is in the memory, and after it has seen a copy completed, so that
//   the program reads what the DMA has written.
//
//     dma_copy  starts a copy of length bytes from src to dst and returns its
//               number; a copy waits its turn while another is running, and
//               one of length 0 completes without copying anything
//     dma_busy  1 while a copy is running
//     dma_done  number of the last copy completed
//     dma_wait  waits until the copy with that number is completed
// -----------------------------------------------------------------------------

#ifndef DMA_H
#define DMA_H

#include <stddef.h>
#include <stdint.h>

uint32_t dma_copy(void *dst, const void *src, size_t length);
int      dma_busy(void);
uint32_t dma_done(void);
void     dma_wait(uint32_t number);

#endif
