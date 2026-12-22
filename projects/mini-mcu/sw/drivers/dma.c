// -----------------------------------------------------------------------------
// Author: Simone Machetti
// SPDX-License-Identifier: Apache-2.0
//
// Description:
//   Driver of the DMA of top_mini_mcu. See dma.h.
// -----------------------------------------------------------------------------

#include "top_mini_mcu_pkg.h"
#include "dma.h"

#define DMA_REG(offset) (*(volatile uint32_t *)(uintptr_t)(DMA_BASE + (offset)))

#define DMA_STATUS      DMA_REG(0x04)
#define DMA_NEXT_ID     DMA_REG(0x44)
#define DMA_DONE_ID     DMA_REG(0x84)
#define DMA_DST_ADDR_LO DMA_REG(0xD0)
#define DMA_DST_ADDR_HI DMA_REG(0xD4)
#define DMA_SRC_ADDR_LO DMA_REG(0xD8)
#define DMA_SRC_ADDR_HI DMA_REG(0xDC)
#define DMA_LENGTH_LO   DMA_REG(0xE0)
#define DMA_LENGTH_HI   DMA_REG(0xE4)

static void fence(void)
{
    __asm__ volatile("fence");
}

uint32_t dma_copy(void *dst, const void *src, size_t length)
{
    fence();
    DMA_DST_ADDR_LO = (uint32_t)(uintptr_t)dst;
    DMA_DST_ADDR_HI = (uint32_t)((uint64_t)(uintptr_t)dst >> 32);
    DMA_SRC_ADDR_LO = (uint32_t)(uintptr_t)src;
    DMA_SRC_ADDR_HI = (uint32_t)((uint64_t)(uintptr_t)src >> 32);
    DMA_LENGTH_LO   = (uint32_t)length;
    DMA_LENGTH_HI   = (uint32_t)((uint64_t)length >> 32);
    return DMA_NEXT_ID;
}

int dma_busy(void)
{
    return DMA_STATUS != 0;
}

uint32_t dma_done(void)
{
    uint32_t number = DMA_DONE_ID;

    fence();
    return number;
}

void dma_wait(uint32_t number)
{
    while ((int32_t)(DMA_DONE_ID - number) < 0);
    fence();
}
