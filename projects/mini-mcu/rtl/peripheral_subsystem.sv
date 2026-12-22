// -----------------------------------------------------------------------------
// Author: Simone Machetti
// SPDX-License-Identifier: Apache-2.0
//
// Description:
//   Peripheral subsystem of top_mini_mcu: the CLINT, the PLIC and the UART on
//   one 32-bit APB bus, behind a single AXI4 slave port. An AXI-to-APB bridge
//   feeds an APB splitter, which selects the peripheral by address using the
//   memory map of top_mini_mcu_pkg. The CLINT gives the timer and software
//   interrupts of the core; its time counter advances on the rising edges of
//   rtc_i. The PLIC gives the external interrupts, with the UART as its source
//   UART_IRQ; its register interface sits behind an APB-to-register bridge.
//   A fourth APB port leaves the subsystem for the registers of the DMA, whose
//   interrupt comes back as source DMA_IRQ of the PLIC.
// -----------------------------------------------------------------------------

`timescale 1 ns/1 ps

`include "register_interface/typedef.svh"
`include "register_interface/assign.svh"

module peripheral_subsystem
    import top_mini_mcu_pkg::*;
    import top_mini_mcu_bus_pkg::*;
(
    input  logic          clk_i,
    input  logic          rst_ni,
    input  logic          rtc_i,
    input  axi_slv_req_t  axi_req_i,
    output axi_slv_resp_t axi_resp_o,
    input  logic          uart_rx_i,
    output logic          uart_tx_o,
    output apb_req_t      dma_apb_req_o,
    input  apb_rsp_t      dma_apb_rsp_i,
    input  logic          dma_irq_i,
    output logic [1:0]    irq_o,
    output logic          ipi_o,
    output logic          time_irq_o
);

    localparam int NUM_APB   = 4;
    localparam int APB_CLINT = 0;
    localparam int APB_PLIC  = 1;
    localparam int APB_UART  = 2;
    localparam int APB_DMA   = 3;

    localparam logic [NUM_APB-1:0][31:0] APB_START = {
        DMA_BASE[31:0],
        UART_BASE[31:0],
        PLIC_BASE[31:0],
        CLINT_BASE[31:0]
    };

    localparam logic [NUM_APB-1:0][31:0] APB_END = {
        DMA_BASE[31:0]   + DMA_SIZE[31:0]   - 32'd1,
        UART_BASE[31:0]  + UART_SIZE[31:0]  - 32'd1,
        PLIC_BASE[31:0]  + PLIC_SIZE[31:0]  - 32'd1,
        CLINT_BASE[31:0] + CLINT_SIZE[31:0] - 32'd1
    };

    `REG_BUS_TYPEDEF_ALL(plic_reg, logic [31:0], logic [31:0], logic [3:0])

    logic                         penable;
    logic                         pwrite;
    logic                         psel;
    logic [31:0]                  paddr;
    logic [31:0]                  pwdata;
    logic [31:0]                  prdata;
    logic                         pready;
    logic                         pslverr;

    logic [NUM_APB-1:0]           s_penable;
    logic [NUM_APB-1:0]           s_pwrite;
    logic [NUM_APB-1:0]           s_psel;
    logic [NUM_APB-1:0][31:0]     s_paddr;
    logic [NUM_APB-1:0][31:0]     s_pwdata;
    logic [NUM_APB-1:0][31:0]     s_prdata;
    logic [NUM_APB-1:0]           s_pready;
    logic [NUM_APB-1:0]           s_pslverr;

    apb_req_t                     clint_req;
    apb_rsp_t                     clint_rsp;
    /* verilator lint_off UNUSEDSIGNAL */
    logic [1:0]                   clint_time_irq;
    logic [1:0]                   clint_ipi;
    /* verilator lint_on UNUSEDSIGNAL */

    plic_reg_req_t                plic_reg_req;
    plic_reg_rsp_t                plic_reg_rsp;
    logic [PLIC_NUM_SOURCES-1:0]  plic_irq_sources;

    logic                         uart_irq;

    REG_BUS #(
        .ADDR_WIDTH(32),
        .DATA_WIDTH(32)
    ) plic_reg_bus (
        .clk_i(clk_i)
    );

    `REG_BUS_ASSIGN_TO_REQ(plic_reg_req, plic_reg_bus)
    `REG_BUS_ASSIGN_FROM_RSP(plic_reg_bus, plic_reg_rsp)

    assign clint_req = '{
        paddr:   s_paddr[APB_CLINT],
        pprot:   '0,
        psel:    s_psel[APB_CLINT],
        penable: s_penable[APB_CLINT],
        pwrite:  s_pwrite[APB_CLINT],
        pwdata:  s_pwdata[APB_CLINT],
        pstrb:   '1
    };

    assign s_prdata[APB_CLINT]  = clint_rsp.prdata;
    assign s_pready[APB_CLINT]  = clint_rsp.pready;
    assign s_pslverr[APB_CLINT] = clint_rsp.pslverr;

    assign dma_apb_req_o = '{
        paddr:   s_paddr[APB_DMA],
        pprot:   '0,
        psel:    s_psel[APB_DMA],
        penable: s_penable[APB_DMA],
        pwrite:  s_pwrite[APB_DMA],
        pwdata:  s_pwdata[APB_DMA],
        pstrb:   '1
    };

    assign s_prdata[APB_DMA]  = dma_apb_rsp_i.prdata;
    assign s_pready[APB_DMA]  = dma_apb_rsp_i.pready;
    assign s_pslverr[APB_DMA] = dma_apb_rsp_i.pslverr;

    assign time_irq_o = clint_time_irq[0];
    assign ipi_o      = clint_ipi[0];

    always_comb begin
        plic_irq_sources             = '0;
        plic_irq_sources[UART_IRQ-1] = uart_irq;
        plic_irq_sources[DMA_IRQ-1]  = dma_irq_i;
    end

    axi2apb_64_32 #(
        .AXI4_ADDRESS_WIDTH(AXI_ADDR_WIDTH),
        .AXI4_RDATA_WIDTH  (AXI_DATA_WIDTH),
        .AXI4_WDATA_WIDTH  (AXI_DATA_WIDTH),
        .AXI4_ID_WIDTH     (AXI_ID_WIDTH_SLV),
        .AXI4_USER_WIDTH   (AXI_USER_WIDTH),
        .BUFF_DEPTH_SLAVE  (2),
        .APB_ADDR_WIDTH    (32)
    ) axi2apb_i (
        .ACLK      (clk_i),
        .ARESETn   (rst_ni),
        .test_en_i (1'b0),
        .AWID_i    (axi_req_i.aw.id),
        .AWADDR_i  (axi_req_i.aw.addr),
        .AWLEN_i   (axi_req_i.aw.len),
        .AWSIZE_i  (axi_req_i.aw.size),
        .AWBURST_i (axi_req_i.aw.burst),
        .AWLOCK_i  (axi_req_i.aw.lock),
        .AWCACHE_i (axi_req_i.aw.cache),
        .AWPROT_i  (axi_req_i.aw.prot),
        .AWREGION_i(axi_req_i.aw.region),
        .AWUSER_i  (axi_req_i.aw.user),
        .AWQOS_i   (axi_req_i.aw.qos),
        .AWVALID_i (axi_req_i.aw_valid),
        .AWREADY_o (axi_resp_o.aw_ready),
        .WDATA_i   (axi_req_i.w.data),
        .WSTRB_i   (axi_req_i.w.strb),
        .WLAST_i   (axi_req_i.w.last),
        .WUSER_i   (axi_req_i.w.user),
        .WVALID_i  (axi_req_i.w_valid),
        .WREADY_o  (axi_resp_o.w_ready),
        .BID_o     (axi_resp_o.b.id),
        .BRESP_o   (axi_resp_o.b.resp),
        .BVALID_o  (axi_resp_o.b_valid),
        .BUSER_o   (axi_resp_o.b.user),
        .BREADY_i  (axi_req_i.b_ready),
        .ARID_i    (axi_req_i.ar.id),
        .ARADDR_i  (axi_req_i.ar.addr),
        .ARLEN_i   (axi_req_i.ar.len),
        .ARSIZE_i  (axi_req_i.ar.size),
        .ARBURST_i (axi_req_i.ar.burst),
        .ARLOCK_i  (axi_req_i.ar.lock),
        .ARCACHE_i (axi_req_i.ar.cache),
        .ARPROT_i  (axi_req_i.ar.prot),
        .ARREGION_i(axi_req_i.ar.region),
        .ARUSER_i  (axi_req_i.ar.user),
        .ARQOS_i   (axi_req_i.ar.qos),
        .ARVALID_i (axi_req_i.ar_valid),
        .ARREADY_o (axi_resp_o.ar_ready),
        .RID_o     (axi_resp_o.r.id),
        .RDATA_o   (axi_resp_o.r.data),
        .RRESP_o   (axi_resp_o.r.resp),
        .RLAST_o   (axi_resp_o.r.last),
        .RUSER_o   (axi_resp_o.r.user),
        .RVALID_o  (axi_resp_o.r_valid),
        .RREADY_i  (axi_req_i.r_ready),
        .PENABLE   (penable),
        .PWRITE    (pwrite),
        .PADDR     (paddr),
        .PSEL      (psel),
        .PWDATA    (pwdata),
        .PRDATA    (prdata),
        .PREADY    (pready),
        .PSLVERR   (pslverr)
    );

    apb_node #(
        .NB_MASTER     (NUM_APB),
        .APB_DATA_WIDTH(32),
        .APB_ADDR_WIDTH(32)
    ) apb_node_i (
        .penable_i   (penable),
        .pwrite_i    (pwrite),
        .paddr_i     (paddr),
        .psel_i      (psel),
        .pwdata_i    (pwdata),
        .prdata_o    (prdata),
        .pready_o    (pready),
        .pslverr_o   (pslverr),
        .penable_o   (s_penable),
        .pwrite_o    (s_pwrite),
        .paddr_o     (s_paddr),
        .psel_o      (s_psel),
        .pwdata_o    (s_pwdata),
        .prdata_i    (s_prdata),
        .pready_i    (s_pready),
        .pslverr_i   (s_pslverr),
        .START_ADDR_i(APB_START),
        .END_ADDR_i  (APB_END)
    );

    clint #(
        .apb_req_t(apb_req_t),
        .apb_rsp_t(apb_rsp_t)
    ) clint_i (
        .clk_i      (clk_i),
        .rst_ni     (rst_ni),
        .testmode_i (1'b0),
        .apb_req_i  (clint_req),
        .apb_rsp_o  (clint_rsp),
        .rtc_i      (rtc_i),
        .timer_irq_o(clint_time_irq),
        .ipi_o      (clint_ipi)
    );

    apb_to_reg plic_apb2reg_i (
        .clk_i    (clk_i),
        .rst_ni   (rst_ni),
        .penable_i(s_penable[APB_PLIC]),
        .pwrite_i (s_pwrite[APB_PLIC]),
        .paddr_i  (s_paddr[APB_PLIC]),
        .psel_i   (s_psel[APB_PLIC]),
        .pwdata_i (s_pwdata[APB_PLIC]),
        .prdata_o (s_prdata[APB_PLIC]),
        .pready_o (s_pready[APB_PLIC]),
        .pslverr_o(s_pslverr[APB_PLIC]),
        .reg_o    (plic_reg_bus)
    );

    plic_top #(
        .N_SOURCE (PLIC_NUM_SOURCES),
        .N_TARGET (PLIC_NUM_TARGETS),
        .MAX_PRIO (PLIC_MAX_PRIO),
        .reg_req_t(plic_reg_req_t),
        .reg_rsp_t(plic_reg_rsp_t)
    ) plic_i (
        .clk_i        (clk_i),
        .rst_ni       (rst_ni),
        .req_i        (plic_reg_req),
        .resp_o       (plic_reg_rsp),
        .le_i         ('0),
        .irq_sources_i(plic_irq_sources),
        .eip_targets_o(irq_o)
    );

    /* verilator lint_off PINCONNECTEMPTY */
    apb_uart uart_i (
        .CLK    (clk_i),
        .RSTN   (rst_ni),
        .PSEL   (s_psel[APB_UART]),
        .PENABLE(s_penable[APB_UART]),
        .PWRITE (s_pwrite[APB_UART]),
        .PADDR  (s_paddr[APB_UART][4:2]),
        .PWDATA (s_pwdata[APB_UART]),
        .PRDATA (s_prdata[APB_UART]),
        .PREADY (s_pready[APB_UART]),
        .PSLVERR(s_pslverr[APB_UART]),
        .INT    (uart_irq),
        .OUT1N  (),
        .OUT2N  (),
        .RTSN   (),
        .DTRN   (),
        .CTSN   (1'b0),
        .DSRN   (1'b0),
        .DCDN   (1'b0),
        .RIN    (1'b0),
        .SIN    (uart_rx_i),
        .SOUT   (uart_tx_o)
    );
    /* verilator lint_on PINCONNECTEMPTY */

endmodule
