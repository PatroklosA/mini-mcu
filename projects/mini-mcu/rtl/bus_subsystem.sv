// -----------------------------------------------------------------------------
// Author: Simone Machetti
// SPDX-License-Identifier: Apache-2.0
//
// Description:
//   Bus subsystem of top_mini_mcu: the AXI4 crossbar. It connects the masters
//   (the CPU, the debug module and, when it is in the design, the DMA) to the
//   slaves (debug memory, boot ROM, APB peripherals and one per RAM bank),
//   routing each access by the address rules built from the memory map of
//   top_mini_mcu_pkg. The peripherals share one slave port. An access to an
//   address outside the map is answered with a bus error by the error slave
//   inside the crossbar; so is an access to the DMA region when the DMA is not
//   in the design, since its rule is then left out. A master may have eight
//   accesses open at a time: the crossbar holds a write back while a master
//   has as many reads open, and with one a master that reads and writes
//   together would stop.
// -----------------------------------------------------------------------------

`timescale 1 ns/1 ps

module bus_subsystem
    import top_mini_mcu_pkg::*;
    import top_mini_mcu_bus_pkg::*;
(
    input  logic                            clk_i,
    input  logic                            rst_ni,
    input  axi_mst_req_t  [NUM_MASTERS-1:0] mst_req_i,
    output axi_mst_resp_t [NUM_MASTERS-1:0] mst_resp_o,
    output axi_slv_req_t  [ NUM_SLAVES-1:0] slv_req_o,
    input  axi_slv_resp_t [ NUM_SLAVES-1:0] slv_resp_i
);

    localparam int NUM_RULES = 5 + RAM_NUM_BANKS + (DMA_EN ? 1 : 0);

    localparam axi_pkg::xbar_cfg_t CFG = '{
        NoSlvPorts:         NUM_MASTERS,
        NoMstPorts:         NUM_SLAVES,
        MaxMstTrans:        8,
        MaxSlvTrans:        1,
        FallThrough:        1'b0,
        LatencyMode:        axi_pkg::NO_LATENCY,
        AxiIdWidthSlvPorts: AXI_ID_WIDTH_MST,
        AxiIdUsedSlvPorts:  AXI_ID_WIDTH_MST,
        UniqueIds:          1'b0,
        AxiAddrWidth:       AXI_ADDR_WIDTH,
        AxiDataWidth:       AXI_DATA_WIDTH,
        NoAddrRules:        NUM_RULES
    };

    function automatic axi_pkg::xbar_rule_64_t [NUM_RULES-1:0] addr_map();
        addr_map[0] = '{idx: SLAVE_DEBUG,    start_addr: DEBUG_BASE,    end_addr: DEBUG_BASE    + DEBUG_SIZE};
        addr_map[1] = '{idx: SLAVE_BOOT_ROM, start_addr: BOOT_ROM_BASE, end_addr: BOOT_ROM_BASE + BOOT_ROM_SIZE};
        addr_map[2] = '{idx: SLAVE_APB,      start_addr: CLINT_BASE,    end_addr: CLINT_BASE    + CLINT_SIZE};
        addr_map[3] = '{idx: SLAVE_APB,      start_addr: PLIC_BASE,     end_addr: PLIC_BASE     + PLIC_SIZE};
        addr_map[4] = '{idx: SLAVE_APB,      start_addr: UART_BASE,     end_addr: UART_BASE     + UART_SIZE};
        /* verilator lint_off UNUSEDSIGNAL */
        for (int unsigned i = 0; i < RAM_NUM_BANKS; i++) begin
            addr_map[5+i] = '{
                idx:        SLAVE_RAM + i,
                start_addr: RAM_BASE + 64'(i) * RAM_BANK_SIZE,
                end_addr:   RAM_BASE + 64'(i + 1) * RAM_BANK_SIZE
            };
        end
        /* verilator lint_on UNUSEDSIGNAL */
        if (DMA_EN) begin
            addr_map[NUM_RULES-1] = '{idx: SLAVE_APB, start_addr: DMA_BASE, end_addr: DMA_BASE + DMA_SIZE};
        end
    endfunction

    localparam axi_pkg::xbar_rule_64_t [NUM_RULES-1:0] ADDR_MAP = addr_map();

    axi_xbar #(
        .Cfg          (CFG),
        .ATOPs        (1'b1),
        .slv_aw_chan_t(axi_mst_aw_chan_t),
        .mst_aw_chan_t(axi_slv_aw_chan_t),
        .w_chan_t     (axi_mst_w_chan_t),
        .slv_b_chan_t (axi_mst_b_chan_t),
        .mst_b_chan_t (axi_slv_b_chan_t),
        .slv_ar_chan_t(axi_mst_ar_chan_t),
        .mst_ar_chan_t(axi_slv_ar_chan_t),
        .slv_r_chan_t (axi_mst_r_chan_t),
        .mst_r_chan_t (axi_slv_r_chan_t),
        .slv_req_t    (axi_mst_req_t),
        .slv_resp_t   (axi_mst_resp_t),
        .mst_req_t    (axi_slv_req_t),
        .mst_resp_t   (axi_slv_resp_t),
        .rule_t       (axi_pkg::xbar_rule_64_t)
    ) axi_xbar_i (
        .clk_i                (clk_i),
        .rst_ni               (rst_ni),
        .test_i               (1'b0),
        .slv_ports_req_i      (mst_req_i),
        .slv_ports_resp_o     (mst_resp_o),
        .mst_ports_req_o      (slv_req_o),
        .mst_ports_resp_i     (slv_resp_i),
        .addr_map_i           (ADDR_MAP),
        .en_default_mst_port_i('0),
        .default_mst_port_i   ('0)
    );

endmodule
