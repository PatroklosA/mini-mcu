// -----------------------------------------------------------------------------
// Author: Simone Machetti
// SPDX-License-Identifier: Apache-2.0
//
// Description:
//   Simulation system around the CVA6 pipeline: a CPU subsystem (the pipeline
//   and its caches), an AXI4 crossbar, a memory subsystem (boot ROM and RAM), a
//   peripheral subsystem (CLINT, PLIC and UART on an APB bus), a debug
//   subsystem (the debug module behind JTAG) and, with the define DMA, a DMA
//   subsystem. With the define MEM_MODEL, mem_latency_model sits between the
//   CPU subsystem and the crossbar and delays the answers of the RAM by the
//   latency of the memory hierarchy behind the L1 caches of the core. Only the
//   pipeline, top_esa_core inside the CPU subsystem, is synthesized; the rest
//   exists to run and debug bare-metal programs on it in simulation.
//
//   After reset the core starts in the boot ROM, at the entry boot_select_i
//   chooses: 0 jumps to the program in the RAM, 1 waits for the debugger. The
//   debug module can reset everything but itself. The memory map is in
//   top_mini_mcu_pkg; the memory regions in the configuration of the core must
//   match it, which is checked at elaboration.
// -----------------------------------------------------------------------------

`timescale 1 ns/1 ps

module top_mini_mcu
    import top_esa_core_types_pkg::CVA6Cfg;
    import top_mini_mcu_pkg::*;
    import top_mini_mcu_bus_pkg::*;
(
    input  logic clk_i,
    input  logic rst_ni,
    input  logic boot_select_i,
    input  logic rtc_i,
    input  logic jtag_tck_i,
    input  logic jtag_tms_i,
    input  logic jtag_trst_ni,
    input  logic jtag_tdi_i,
    output logic jtag_tdo_o,
    input  logic uart_rx_i,
    output logic uart_tx_o
);

    localparam bit MEMORY_MAP_OK =
        CVA6Cfg.CachedRegionAddrBase[0]  == RAM_BASE &&
        CVA6Cfg.CachedRegionLength[0]    == RAM_SIZE &&
        CVA6Cfg.ExecuteRegionAddrBase[0] == DEBUG_BASE &&
        CVA6Cfg.ExecuteRegionLength[0]   == DEBUG_SIZE &&
        CVA6Cfg.ExecuteRegionAddrBase[1] == BOOT_ROM_BASE &&
        CVA6Cfg.ExecuteRegionLength[1]   == BOOT_ROM_SIZE &&
        CVA6Cfg.ExecuteRegionAddrBase[2] == RAM_BASE &&
        CVA6Cfg.ExecuteRegionLength[2]   == RAM_SIZE &&
        CVA6Cfg.NonIdempotentAddrBase[0] == CLINT_BASE &&
        CVA6Cfg.NonIdempotentLength[0]   == CLINT_SIZE &&
        CVA6Cfg.NonIdempotentAddrBase[1] == PLIC_BASE &&
        CVA6Cfg.NonIdempotentLength[1]   == PLIC_SIZE &&
        CVA6Cfg.NonIdempotentAddrBase[2] == UART_BASE &&
        CVA6Cfg.NonIdempotentLength[2]   == UART_SIZE &&
        CVA6Cfg.NonIdempotentAddrBase[3] == DMA_BASE &&
        CVA6Cfg.NonIdempotentLength[3]   == DMA_SIZE &&
        CVA6Cfg.DmBaseAddress            == DEBUG_BASE;

    logic                            sys_rst_n;
    logic                            ndmreset;
    logic                            debug_req;
    logic [                     1:0] irq;
    logic                            ipi;
    logic                            time_irq;
    /* verilator lint_off UNUSEDSIGNAL */
    apb_req_t                        dma_apb_req;
    /* verilator lint_on UNUSEDSIGNAL */
    apb_rsp_t                        dma_apb_rsp;
    logic                            dma_irq;
    logic [        CVA6Cfg.VLEN-1:0] boot_addr;

    axi_mst_req_t                    cpu_req;
    axi_mst_resp_t                   cpu_resp;
    axi_mst_req_t  [NUM_MASTERS-1:0] mst_req;
    axi_mst_resp_t [NUM_MASTERS-1:0] mst_resp;
    axi_slv_req_t  [ NUM_SLAVES-1:0] slv_req;
    axi_slv_resp_t [ NUM_SLAVES-1:0] slv_resp;

    if (!MEMORY_MAP_OK) begin : gen_bad_memory_map
        $fatal(1, "The memory regions of top_esa_core_pkg do not match top_mini_mcu_pkg");
    end

    assign boot_addr = boot_select_i ? BOOT_ADDR_DEBUG[CVA6Cfg.VLEN-1:0]
                                     : BOOT_ADDR_RAM[CVA6Cfg.VLEN-1:0];

    /* verilator lint_off PINCONNECTEMPTY */
    rstgen rstgen_i (
        .clk_i      (clk_i),
        .rst_ni     (rst_ni & ~ndmreset),
        .test_mode_i(1'b0),
        .rst_no     (sys_rst_n),
        .init_no    ()
    );
    /* verilator lint_on PINCONNECTEMPTY */

    cpu_subsystem cpu_subsystem_i (
        .clk_i      (clk_i),
        .rst_ni     (sys_rst_n),
        .boot_addr_i(boot_addr),
        .irq_i      (irq),
        .ipi_i      (ipi),
        .time_irq_i (time_irq),
        .debug_req_i(debug_req),
        .axi_req_o  (cpu_req),
        .axi_resp_i (cpu_resp)
    );

    if (MEM_MODEL_EN) begin : gen_mem_model
        mem_latency_model mem_latency_model_i (
            .clk_i     (clk_i),
            .rst_ni    (sys_rst_n),
            .cpu_req_i (cpu_req),
            .cpu_resp_o(cpu_resp),
            .bus_req_o (mst_req[MASTER_CPU]),
            .bus_resp_i(mst_resp[MASTER_CPU])
        );
    end else begin : gen_no_mem_model
        assign mst_req[MASTER_CPU] = cpu_req;
        assign cpu_resp            = mst_resp[MASTER_CPU];
    end

    bus_subsystem bus_subsystem_i (
        .clk_i     (clk_i),
        .rst_ni    (sys_rst_n),
        .mst_req_i (mst_req),
        .mst_resp_o(mst_resp),
        .slv_req_o (slv_req),
        .slv_resp_i(slv_resp)
    );

    memory_subsystem memory_subsystem_i (
        .clk_i     (clk_i),
        .rst_ni    (sys_rst_n),
        .rom_req_i (slv_req[SLAVE_BOOT_ROM]),
        .rom_resp_o(slv_resp[SLAVE_BOOT_ROM]),
        .ram_req_i (slv_req[SLAVE_RAM+:RAM_NUM_BANKS]),
        .ram_resp_o(slv_resp[SLAVE_RAM+:RAM_NUM_BANKS])
    );

    peripheral_subsystem peripheral_subsystem_i (
        .clk_i        (clk_i),
        .rst_ni       (sys_rst_n),
        .rtc_i        (rtc_i),
        .axi_req_i    (slv_req[SLAVE_APB]),
        .axi_resp_o   (slv_resp[SLAVE_APB]),
        .uart_rx_i    (uart_rx_i),
        .uart_tx_o    (uart_tx_o),
        .dma_apb_req_o(dma_apb_req),
        .dma_apb_rsp_i(dma_apb_rsp),
        .dma_irq_i    (dma_irq),
        .irq_o        (irq),
        .ipi_o        (ipi),
        .time_irq_o   (time_irq)
    );

    if (DMA_EN) begin : gen_dma
        dma_subsystem dma_subsystem_i (
            .clk_i     (clk_i),
            .rst_ni    (sys_rst_n),
            .apb_req_i (dma_apb_req),
            .apb_rsp_o (dma_apb_rsp),
            .axi_req_o (mst_req[MASTER_DMA]),
            .axi_resp_i(mst_resp[MASTER_DMA]),
            .irq_o     (dma_irq)
        );
    end else begin : gen_no_dma
        assign dma_apb_rsp = '{pready: 1'b1, prdata: '0, pslverr: 1'b1};
        assign dma_irq     = 1'b0;
    end

    debug_subsystem debug_subsystem_i (
        .clk_i       (clk_i),
        .rst_ni      (rst_ni),
        .jtag_tck_i  (jtag_tck_i),
        .jtag_tms_i  (jtag_tms_i),
        .jtag_trst_ni(jtag_trst_ni),
        .jtag_tdi_i  (jtag_tdi_i),
        .jtag_tdo_o  (jtag_tdo_o),
        .debug_req_o (debug_req),
        .ndmreset_o  (ndmreset),
        .mst_req_o   (mst_req[MASTER_DEBUG]),
        .mst_resp_i  (mst_resp[MASTER_DEBUG]),
        .slv_req_i   (slv_req[SLAVE_DEBUG]),
        .slv_resp_o  (slv_resp[SLAVE_DEBUG])
    );

endmodule
