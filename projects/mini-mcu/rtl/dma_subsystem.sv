// -----------------------------------------------------------------------------
// Author: Simone Machetti
// SPDX-License-Identifier: Apache-2.0
//
// Description:
//   DMA subsystem of top_mini_mcu: a DMA that copies a block of memory from one
//   address to another on its own AXI4 master port, built from the iDMA of the
//   PULP platform. The register frontend, behind an APB-to-register bridge,
//   takes the source address, the destination address and the length; reading
//   its next_id register starts the copy and returns the number of the
//   transfer. A two-entry queue holds the transfers that wait. The backend
//   splits a transfer into AXI4 bursts of any alignment, and a join merges its
//   read and write ports into the master port. The done_id register gives the
//   number of the last transfer completed.
//
//   The interrupt is ours, iDMA has none: irq_o rises when a transfer completes
//   and falls when the done_id register is read.
// -----------------------------------------------------------------------------

`timescale 1 ns/1 ps

`include "idma/typedef.svh"
`include "register_interface/typedef.svh"
`include "register_interface/assign.svh"

module dma_subsystem
    import top_mini_mcu_bus_pkg::*;
(
    input  logic          clk_i,
    input  logic          rst_ni,
    /* verilator lint_off UNUSEDSIGNAL */
    input  apb_req_t      apb_req_i,
    /* verilator lint_on UNUSEDSIGNAL */
    output apb_rsp_t      apb_rsp_o,
    output axi_mst_req_t  axi_req_o,
    input  axi_mst_resp_t axi_resp_i,
    output logic          irq_o
);

    localparam int ID_WIDTH       = 32;
    localparam int LENGTH_WIDTH   = 32;
    localparam int QUEUE_DEPTH    = 2;
    localparam int BUFFER_DEPTH   = 3;
    localparam int BURSTS_PENDING = 3;

    typedef logic [LENGTH_WIDTH-1:0] length_t;

    typedef struct packed {
        axi_mst_ar_chan_t ar_chan;
    } axi_read_meta_t;

    typedef struct packed {
        axi_read_meta_t axi;
    } read_meta_t;

    typedef struct packed {
        axi_mst_aw_chan_t aw_chan;
    } axi_write_meta_t;

    typedef struct packed {
        axi_write_meta_t axi;
    } write_meta_t;

    `IDMA_TYPEDEF_FULL_REQ_T(dma_req_t, axi_id_mst_t, axi_addr_t, length_t)
    `IDMA_TYPEDEF_FULL_RSP_T(dma_rsp_t, axi_addr_t)

    `REG_BUS_TYPEDEF_ALL(dma_reg, logic [31:0], logic [31:0], logic [3:0])

    dma_reg_req_t         reg_req;
    dma_reg_rsp_t         reg_rsp;

    dma_req_t             frontend_req;
    logic                 frontend_valid;
    logic                 frontend_ready;

    dma_req_t             backend_req;
    logic                 backend_valid;
    logic                 backend_ready;

    /* verilator lint_off UNUSEDSIGNAL */
    dma_rsp_t             backend_rsp;
    /* verilator lint_on UNUSEDSIGNAL */
    logic                 backend_rsp_valid;

    logic                 issue;
    logic                 retire;
    logic [ID_WIDTH-1:0]  next_id;
    logic [ID_WIDTH-1:0]  done_id;
    logic                 done_id_read;

    idma_pkg::idma_busy_t busy;

    axi_mst_req_t         axi_read_req;
    axi_mst_resp_t        axi_read_resp;
    axi_mst_req_t         axi_write_req;
    axi_mst_resp_t        axi_write_resp;

    REG_BUS #(
        .ADDR_WIDTH(32),
        .DATA_WIDTH(32)
    ) reg_bus (
        .clk_i(clk_i)
    );

    `REG_BUS_ASSIGN_TO_REQ(reg_req, reg_bus)
    `REG_BUS_ASSIGN_FROM_RSP(reg_bus, reg_rsp)

    assign issue  = frontend_valid && frontend_ready;
    assign retire = backend_rsp_valid;

    assign done_id_read = reg_req.valid && reg_rsp.ready && !reg_req.write &&
                          (reg_req.addr[idma_reg64_1d_reg_pkg::BlockAw-1:0] ==
                           idma_reg64_1d_reg_pkg::IDMA_REG64_1D_DONE_ID_0_OFFSET);

    always_ff @(posedge clk_i or negedge rst_ni) begin
        if (!rst_ni) begin
            irq_o <= 1'b0;
        end else if (retire) begin
            irq_o <= 1'b1;
        end else if (done_id_read) begin
            irq_o <= 1'b0;
        end
    end

    apb_to_reg apb2reg_i (
        .clk_i    (clk_i),
        .rst_ni   (rst_ni),
        .penable_i(apb_req_i.penable),
        .pwrite_i (apb_req_i.pwrite),
        .paddr_i  (apb_req_i.paddr),
        .psel_i   (apb_req_i.psel),
        .pwdata_i (apb_req_i.pwdata),
        .prdata_o (apb_rsp_o.prdata),
        .pready_o (apb_rsp_o.pready),
        .pslverr_o(apb_rsp_o.pslverr),
        .reg_o    (reg_bus)
    );

    /* verilator lint_off PINCONNECTEMPTY */
    idma_reg64_1d #(
        .NumRegs       (1),
        .NumStreams    (1),
        .IdCounterWidth(ID_WIDTH),
        .reg_req_t     (dma_reg_req_t),
        .reg_rsp_t     (dma_reg_rsp_t),
        .dma_req_t     (dma_req_t)
    ) frontend_i (
        .clk_i         (clk_i),
        .rst_ni        (rst_ni),
        .dma_ctrl_req_i(reg_req),
        .dma_ctrl_rsp_o(reg_rsp),
        .dma_req_o     (frontend_req),
        .req_valid_o   (frontend_valid),
        .req_ready_i   (frontend_ready),
        .next_id_i     (next_id),
        .stream_idx_o  (),
        .done_id_i     (done_id),
        .busy_i        (busy),
        .midend_busy_i (1'b0)
    );
    /* verilator lint_on PINCONNECTEMPTY */

    /* verilator lint_off PINCONNECTEMPTY */
    stream_fifo_optimal_wrap #(
        .Depth    (QUEUE_DEPTH),
        .type_t   (dma_req_t),
        .PrintInfo(1'b0)
    ) queue_i (
        .clk_i     (clk_i),
        .rst_ni    (rst_ni),
        .flush_i   (1'b0),
        .testmode_i(1'b0),
        .usage_o   (),
        .data_i    (frontend_req),
        .valid_i   (frontend_valid),
        .ready_o   (frontend_ready),
        .data_o    (backend_req),
        .valid_o   (backend_valid),
        .ready_i   (backend_ready)
    );
    /* verilator lint_on PINCONNECTEMPTY */

    idma_transfer_id_gen #(
        .IdWidth(ID_WIDTH)
    ) id_gen_i (
        .clk_i      (clk_i),
        .rst_ni     (rst_ni),
        .issue_i    (issue),
        .retire_i   (retire),
        .next_o     (next_id),
        .completed_o(done_id)
    );

    /* verilator lint_off PINCONNECTEMPTY */
    idma_backend_rw_axi #(
        .DataWidth           (AXI_DATA_WIDTH),
        .AddrWidth           (AXI_ADDR_WIDTH),
        .UserWidth           (AXI_USER_WIDTH),
        .AxiIdWidth          (AXI_ID_WIDTH_MST),
        .NumAxInFlight       (BURSTS_PENDING),
        .BufferDepth         (BUFFER_DEPTH),
        .TFLenWidth          (LENGTH_WIDTH),
        .MemSysDepth         (0),
        .CombinedShifter     (1'b0),
        .RAWCouplingAvail    (1'b1),
        .MaskInvalidData     (1'b1),
        .HardwareLegalizer   (1'b1),
        .RejectZeroTransfers (1'b1),
        .ErrorCap            (idma_pkg::NO_ERROR_HANDLING),
        .PrintFifoInfo       (1'b0),
        .idma_req_t          (dma_req_t),
        .idma_rsp_t          (dma_rsp_t),
        .idma_eh_req_t       (idma_pkg::idma_eh_req_t),
        .idma_busy_t         (idma_pkg::idma_busy_t),
        .axi_req_t           (axi_mst_req_t),
        .axi_rsp_t           (axi_mst_resp_t),
        .read_meta_channel_t (read_meta_t),
        .write_meta_channel_t(write_meta_t)
    ) backend_i (
        .clk_i          (clk_i),
        .rst_ni         (rst_ni),
        .testmode_i     (1'b0),
        .idma_req_i     (backend_req),
        .req_valid_i    (backend_valid),
        .req_ready_o    (backend_ready),
        .idma_rsp_o     (backend_rsp),
        .rsp_valid_o    (backend_rsp_valid),
        .rsp_ready_i    (1'b1),
        .idma_eh_req_i  ('0),
        .eh_req_valid_i (1'b0),
        .eh_req_ready_o (),
        .axi_read_req_o (axi_read_req),
        .axi_read_rsp_i (axi_read_resp),
        .axi_write_req_o(axi_write_req),
        .axi_write_rsp_i(axi_write_resp),
        .busy_o         (busy)
    );
    /* verilator lint_on PINCONNECTEMPTY */

    axi_rw_join #(
        .axi_req_t (axi_mst_req_t),
        .axi_resp_t(axi_mst_resp_t)
    ) rw_join_i (
        .clk_i           (clk_i),
        .rst_ni          (rst_ni),
        .slv_read_req_i  (axi_read_req),
        .slv_read_resp_o (axi_read_resp),
        .slv_write_req_i (axi_write_req),
        .slv_write_resp_o(axi_write_resp),
        .mst_req_o       (axi_req_o),
        .mst_resp_i      (axi_resp_i)
    );

endmodule
