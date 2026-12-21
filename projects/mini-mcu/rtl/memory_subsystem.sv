// -----------------------------------------------------------------------------
// Author: Simone Machetti
// SPDX-License-Identifier: Apache-2.0
//
// Description:
//   Memory subsystem of top_mini_mcu: the boot ROM and the RAM banks, each on
//   its own AXI4 slave port. The boot ROM, behind an AXI-to-memory bridge,
//   holds the code the core runs after reset. A RAM bank is a single-port
//   memory: its array is behavioural, holds 64-bit words, and starts at zero; a
//   testbench preloads the program into it.
//
//   A master that reads and writes the same bank at once, as a DMA does, needs
//   its write to go on while its read burst is open. So each bank has two
//   bridges, one for reads and one for writes, after a splitter, and the two
//   share the one port of the memory: when both ask, they take turns, a word
//   each. In front, an atomics adapter resolves the atomic bursts and the
//   exclusive accesses that the data cache sends for the A extension into
//   plain reads and writes. After it, the address of a write goes through a
//   register: the adapter sends the data of a write only once its address has
//   been taken, and the bridge takes the address only together with the first
//   data.
// -----------------------------------------------------------------------------

`timescale 1 ns/1 ps

`include "axi/assign.svh"

module memory_subsystem
    import top_mini_mcu_pkg::*;
    import top_mini_mcu_bus_pkg::*;
(
    input  logic                              clk_i,
    input  logic                              rst_ni,
    input  axi_slv_req_t                      rom_req_i,
    output axi_slv_resp_t                     rom_resp_o,
    input  axi_slv_req_t  [RAM_NUM_BANKS-1:0] ram_req_i,
    output axi_slv_resp_t [RAM_NUM_BANKS-1:0] ram_resp_o
);

    localparam int ROM_NUM_WORDS  = int'(BOOT_ROM_SIZE / 8);
    localparam int RAM_NUM_WORDS  = int'(RAM_BANK_SIZE / 8);
    localparam int RAM_ADDR_WIDTH = $clog2(RAM_NUM_WORDS);

    logic                        rom_req;
    /* verilator lint_off UNUSEDSIGNAL */
    logic [  AXI_ADDR_WIDTH-1:0] rom_addr;
    /* verilator lint_on UNUSEDSIGNAL */
    logic [  AXI_DATA_WIDTH-1:0] rom_rdata;

    logic [RAM_NUM_BANKS-1:0]                       ram_req;
    logic [RAM_NUM_BANKS-1:0]                       ram_we;
    /* verilator lint_off UNUSEDSIGNAL */
    logic [RAM_NUM_BANKS-1:0][  AXI_ADDR_WIDTH-1:0] ram_addr;
    logic [RAM_NUM_BANKS-1:0][  AXI_ADDR_WIDTH-1:0] ram_rd_addr;
    logic [RAM_NUM_BANKS-1:0][  AXI_ADDR_WIDTH-1:0] ram_wr_addr;
    /* verilator lint_on UNUSEDSIGNAL */
    logic [RAM_NUM_BANKS-1:0][AXI_DATA_WIDTH/8-1:0] ram_be;
    logic [RAM_NUM_BANKS-1:0][  AXI_DATA_WIDTH-1:0] ram_wdata;
    logic [RAM_NUM_BANKS-1:0][  AXI_DATA_WIDTH-1:0] ram_rdata;

    logic [RAM_NUM_BANKS-1:0]                       ram_rd_req;
    logic [RAM_NUM_BANKS-1:0]                       ram_rd_gnt;
    logic [RAM_NUM_BANKS-1:0]                       ram_rd_rvalid;
    logic [RAM_NUM_BANKS-1:0]                       ram_wr_req;
    logic [RAM_NUM_BANKS-1:0]                       ram_wr_gnt;
    logic [RAM_NUM_BANKS-1:0]                       ram_wr_rvalid;
    logic [RAM_NUM_BANKS-1:0]                       ram_wr_turn;

    axi_slv_req_t     [RAM_NUM_BANKS-1:0] ram_mem_req;
    axi_slv_resp_t    [RAM_NUM_BANKS-1:0] ram_mem_resp;
    axi_slv_req_t     [RAM_NUM_BANKS-1:0] ram_reg_req;
    axi_slv_resp_t    [RAM_NUM_BANKS-1:0] ram_reg_resp;
    axi_slv_req_t     [RAM_NUM_BANKS-1:0] ram_rd_axi_req;
    axi_slv_resp_t    [RAM_NUM_BANKS-1:0] ram_rd_axi_resp;
    axi_slv_req_t     [RAM_NUM_BANKS-1:0] ram_wr_axi_req;
    axi_slv_resp_t    [RAM_NUM_BANKS-1:0] ram_wr_axi_resp;
    axi_slv_aw_chan_t [RAM_NUM_BANKS-1:0] ram_aw;
    logic             [RAM_NUM_BANKS-1:0] ram_aw_valid;
    logic             [RAM_NUM_BANKS-1:0] ram_aw_ready;

    AXI_BUS #(
        .AXI_ADDR_WIDTH(AXI_ADDR_WIDTH),
        .AXI_DATA_WIDTH(AXI_DATA_WIDTH),
        .AXI_ID_WIDTH  (AXI_ID_WIDTH_SLV),
        .AXI_USER_WIDTH(AXI_USER_WIDTH)
    ) rom_axi ();

    `AXI_ASSIGN_FROM_REQ(rom_axi, rom_req_i)
    `AXI_ASSIGN_TO_RESP(rom_resp_o, rom_axi)

    assign ram_wr_gnt = ram_wr_req & (~ram_rd_req | ram_wr_turn);
    assign ram_rd_gnt = ram_rd_req & ~ram_wr_gnt;
    assign ram_req    = ram_rd_gnt | ram_wr_gnt;
    assign ram_we     = ram_wr_gnt;

    always_comb begin
        for (int i = 0; i < RAM_NUM_BANKS; i++) begin
            ram_addr[i] = ram_wr_gnt[i] ? ram_wr_addr[i] : ram_rd_addr[i];
        end
    end

    always_ff @(posedge clk_i or negedge rst_ni) begin
        if (!rst_ni) begin
            ram_rd_rvalid <= '0;
            ram_wr_rvalid <= '0;
            ram_wr_turn   <= '0;
        end else begin
            ram_rd_rvalid <= ram_rd_gnt;
            ram_wr_rvalid <= ram_wr_gnt;
            ram_wr_turn   <= (ram_wr_turn | ram_rd_gnt) & ~ram_wr_gnt;
        end
    end

    /* verilator lint_off PINCONNECTEMPTY */
    axi2mem #(
        .AXI_ID_WIDTH  (AXI_ID_WIDTH_SLV),
        .AXI_ADDR_WIDTH(AXI_ADDR_WIDTH),
        .AXI_DATA_WIDTH(AXI_DATA_WIDTH),
        .AXI_USER_WIDTH(AXI_USER_WIDTH)
    ) rom_axi2mem_i (
        .clk_i (clk_i),
        .rst_ni(rst_ni),
        .slave (rom_axi),
        .req_o (rom_req),
        .we_o  (),
        .addr_o(rom_addr),
        .be_o  (),
        .user_o(),
        .data_o(),
        .user_i('0),
        .data_i(rom_rdata)
    );
    /* verilator lint_on PINCONNECTEMPTY */

    boot_rom #(
        .NUM_WORDS(ROM_NUM_WORDS)
    ) boot_rom_i (
        .clk_i  (clk_i),
        .req_i  (rom_req),
        .addr_i (rom_addr[$clog2(ROM_NUM_WORDS)+2:3]),
        .rdata_o(rom_rdata)
    );

    for (genvar i = 0; i < RAM_NUM_BANKS; i++) begin : gen_ram_bank

        AXI_BUS #(
            .AXI_ADDR_WIDTH(AXI_ADDR_WIDTH),
            .AXI_DATA_WIDTH(AXI_DATA_WIDTH),
            .AXI_ID_WIDTH  (AXI_ID_WIDTH_SLV),
            .AXI_USER_WIDTH(AXI_USER_WIDTH)
        ) ram_axi ();

        AXI_BUS #(
            .AXI_ADDR_WIDTH(AXI_ADDR_WIDTH),
            .AXI_DATA_WIDTH(AXI_DATA_WIDTH),
            .AXI_ID_WIDTH  (AXI_ID_WIDTH_SLV),
            .AXI_USER_WIDTH(AXI_USER_WIDTH)
        ) ram_mem_axi ();

        `AXI_ASSIGN_FROM_REQ(ram_axi, ram_req_i[i])
        `AXI_ASSIGN_TO_RESP(ram_resp_o[i], ram_axi)

        axi_riscv_atomics_wrap #(
            .AXI_ADDR_WIDTH    (AXI_ADDR_WIDTH),
            .AXI_DATA_WIDTH    (AXI_DATA_WIDTH),
            .AXI_ID_WIDTH      (AXI_ID_WIDTH_SLV),
            .AXI_USER_WIDTH    (AXI_USER_WIDTH),
            .AXI_MAX_WRITE_TXNS(1),
            .RISCV_WORD_WIDTH  (AXI_DATA_WIDTH)
        ) ram_atomics_i (
            .clk_i (clk_i),
            .rst_ni(rst_ni),
            .mst   (ram_mem_axi),
            .slv   (ram_axi)
        );

        `AXI_ASSIGN_TO_REQ(ram_mem_req[i], ram_mem_axi)
        `AXI_ASSIGN_FROM_RESP(ram_mem_axi, ram_mem_resp[i])

        always_comb begin
            ram_reg_req[i]           = ram_mem_req[i];
            ram_reg_req[i].aw        = ram_aw[i];
            ram_reg_req[i].aw_valid  = ram_aw_valid[i];
            ram_mem_resp[i]          = ram_reg_resp[i];
            ram_mem_resp[i].aw_ready = ram_aw_ready[i];
        end

        fall_through_register #(
            .T(axi_slv_aw_chan_t)
        ) ram_aw_reg_i (
            .clk_i     (clk_i),
            .rst_ni    (rst_ni),
            .clr_i     (1'b0),
            .testmode_i(1'b0),
            .valid_i   (ram_mem_req[i].aw_valid),
            .ready_o   (ram_aw_ready[i]),
            .data_i    (ram_mem_req[i].aw),
            .valid_o   (ram_aw_valid[i]),
            .ready_i   (ram_reg_resp[i].aw_ready),
            .data_o    (ram_aw[i])
        );

        axi_rw_split #(
            .axi_req_t (axi_slv_req_t),
            .axi_resp_t(axi_slv_resp_t)
        ) ram_rw_split_i (
            .clk_i           (clk_i),
            .rst_ni          (rst_ni),
            .slv_req_i       (ram_reg_req[i]),
            .slv_resp_o      (ram_reg_resp[i]),
            .mst_read_req_o  (ram_rd_axi_req[i]),
            .mst_read_resp_i (ram_rd_axi_resp[i]),
            .mst_write_req_o (ram_wr_axi_req[i]),
            .mst_write_resp_i(ram_wr_axi_resp[i])
        );

        /* verilator lint_off PINCONNECTEMPTY */
        axi_to_mem #(
            .axi_req_t (axi_slv_req_t),
            .axi_resp_t(axi_slv_resp_t),
            .AddrWidth (AXI_ADDR_WIDTH),
            .DataWidth (AXI_DATA_WIDTH),
            .IdWidth   (AXI_ID_WIDTH_SLV),
            .NumBanks  (1),
            .BufDepth  (1)
        ) ram_rd_axi2mem_i (
            .clk_i       (clk_i),
            .rst_ni      (rst_ni),
            .busy_o      (),
            .axi_req_i   (ram_rd_axi_req[i]),
            .axi_resp_o  (ram_rd_axi_resp[i]),
            .mem_req_o   (ram_rd_req[i]),
            .mem_gnt_i   (ram_rd_gnt[i]),
            .mem_addr_o  (ram_rd_addr[i]),
            .mem_wdata_o (),
            .mem_strb_o  (),
            .mem_atop_o  (),
            .mem_we_o    (),
            .mem_rvalid_i(ram_rd_rvalid[i]),
            .mem_rdata_i (ram_rdata[i])
        );
        /* verilator lint_on PINCONNECTEMPTY */

        /* verilator lint_off PINCONNECTEMPTY */
        axi_to_mem #(
            .axi_req_t (axi_slv_req_t),
            .axi_resp_t(axi_slv_resp_t),
            .AddrWidth (AXI_ADDR_WIDTH),
            .DataWidth (AXI_DATA_WIDTH),
            .IdWidth   (AXI_ID_WIDTH_SLV),
            .NumBanks  (1),
            .BufDepth  (1)
        ) ram_wr_axi2mem_i (
            .clk_i       (clk_i),
            .rst_ni      (rst_ni),
            .busy_o      (),
            .axi_req_i   (ram_wr_axi_req[i]),
            .axi_resp_o  (ram_wr_axi_resp[i]),
            .mem_req_o   (ram_wr_req[i]),
            .mem_gnt_i   (ram_wr_gnt[i]),
            .mem_addr_o  (ram_wr_addr[i]),
            .mem_wdata_o (ram_wdata[i]),
            .mem_strb_o  (ram_be[i]),
            .mem_atop_o  (),
            .mem_we_o    (),
            .mem_rvalid_i(ram_wr_rvalid[i]),
            .mem_rdata_i ('0)
        );
        /* verilator lint_on PINCONNECTEMPTY */

        tc_sram #(
            .NumWords (RAM_NUM_WORDS),
            .DataWidth(AXI_DATA_WIDTH),
            .NumPorts (1),
            .SimInit  ("zeros")
        ) ram_i (
            .clk_i  (clk_i),
            .rst_ni (rst_ni),
            .req_i  (ram_req[i]),
            .we_i   (ram_we[i]),
            .addr_i (ram_addr[i][RAM_ADDR_WIDTH+2:3]),
            .wdata_i(ram_wdata[i]),
            .be_i   (ram_be[i]),
            .rdata_o(ram_rdata[i])
        );

    end

endmodule
