// -----------------------------------------------------------------------------
// Author: Simone Machetti
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.0
//
// Description:
//   Configuration of top_esa_core, the pipeline of the CVA6 core. Every field
//   of the configuration is set here. The values start from the cv32a60x
//   target of the CVA6 repository (Thales) and are changed for an embedded,
//   bare-metal core that always has caches next to it: instruction and data
//   caches (HPDcache) on one AXI bus, atomics, the cycle and instruction
//   counters, the software interrupt and debug support on, the CV-X-IF
//   interface off by default.
//   The fields are described where they are declared, in config_pkg.sv; here
//   they are grouped by topic: basics, technology, pipeline, branch
//   prediction, instruction-set extensions, CV-X-IF, privilege and system,
//   fixed addresses, debug and triggers, PMP, memory regions, memory subsystem
//   and caches, bus, MMU, lockstep. To switch another field per run, add a
//   knob for it.
//
//   The memory regions follow the memory map of the system the core sits in:
//   RAM at 0x8000_0000 (cacheable, executable), boot ROM at 0x0001_0000 and
//   debug memory at 0x0000_0000 (executable), and the CLINT, PLIC, UART and
//   DMA ranges, which are never accessed speculatively. A fence flushes and
//   invalidates the data cache, so that the core sees what another bus master,
//   such as a DMA, wrote to the memory.
//
//   The knobs are preprocessor defines, set on the tool command line
//   (-DXLEN=64). The packages of the core read CVA6ConfigXlen and
//   CVA6ConfigDataUserWidth from this package.
//
// Parameters:
//   XLEN       - width of the core: 32 (default) or 64
//   DUAL_ISSUE - 0 (default) single issue, 1 dual issue
//   FPU        - 0 (default) no FPU, 1 F at 32 bits and F and D at 64 bits
//   CVXIF      - 0 (default) CV-X-IF coprocessor interface off, 1 on
// -----------------------------------------------------------------------------

`ifndef XLEN
`define XLEN 32
`endif

`ifndef DUAL_ISSUE
`define DUAL_ISSUE 0
`endif

`ifndef FPU
`define FPU 0
`endif

`ifndef CVXIF
`define CVXIF 0
`endif

package top_esa_core_pkg;

    localparam CVA6ConfigXlen          = `XLEN;
    localparam CVA6ConfigDataUserWidth = `XLEN;
    localparam CVA6ConfigAxiIdWidth    = 5;
    localparam CVA6ConfigAxiAddrWidth  = 64;
    localparam CVA6ConfigAxiDataWidth  = 64;

    localparam config_pkg::cva6_user_cfg_t cva6_cfg = '{
        XLEN:                     unsigned'(`XLEN),
        VLEN:                     unsigned'(`XLEN),

        FpgaEn:                   bit'(0),
        FpgaAlteraEn:             bit'(0),
        TechnoCut:                bit'(1),

        SuperscalarEn:            bit'(`DUAL_ISSUE),
        ALUBypass:                bit'(0),
        NrCommitPorts:            unsigned'(1),
        NrScoreboardEntries:      unsigned'(`DUAL_ISSUE ? 8 : 4),
        NrLoadBufEntries:         unsigned'(2),
        NrLoadPipeRegs:           int'(0),
        NrStorePipeRegs:          int'(0),
        NrStoreInFlight:          unsigned'(0),
        MaxOutstandingStores:     unsigned'(7),

        BPType:                   config_pkg::BHT,
        BHTEntries:               unsigned'(32),
        BHTHist:                  unsigned'(3),
        BTBEntries:               unsigned'(0),
        RASDepth:                 unsigned'(2),

        RVA:                      bit'(1),
        RVB:                      bit'(1),
        RVC:                      bit'(1),
        RVZCB:                    bit'(1),
        RVZCMP:                   bit'(0),
        RVZCMT:                   bit'(0),
        RVZiCond:                 bit'(0),
        RVZiCbom:                 bit'(0),
        RVZicntr:                 bit'(1),
        RVZifencei:               bit'(1),
        RVZihpm:                  bit'(0),
        ZKN:                      bit'(0),
        RVV:                      bit'(0),
        RVH:                      bit'(0),
        BigEndianEn:              bit'(0),
        RVF:                      bit'(`FPU),
        RVD:                      bit'(`FPU && `XLEN == 64),
        XF16:                     bit'(0),
        XF16ALT:                  bit'(0),
        XF8:                      bit'(0),
        XFVec:                    bit'(0),

        CvxifEn:                  bit'(`CVXIF),
        CoproType:                config_pkg::COPRO_NONE,

        RVS:                      bit'(0),
        RVU:                      bit'(0),
        MmuPresent:               bit'(0),
        SoftwareInterruptEn:      bit'(1),
        PerfCounterEn:            bit'(0),
        TvalEn:                   bit'(0),
        DirectVecOnly:            bit'(1),

        HaltAddress:              64'h800,
        ExceptionAddress:         64'h808,
        DmBaseAddress:            64'h0,

        DebugEn:                  bit'(1),
        Sdtrig:                   bit'(0),
        SdtrigMcontrol6:          bit'(0),
        SdtrigMcontrol6ExecAddr:  bit'(0),
        SdtrigMcontrol6ExecData:  bit'(0),
        SdtrigMcontrol6Store:     bit'(0),
        SdtrigMcontrol6LoadAddr:  bit'(0),
        SdtrigMcontrol6LoadData:  bit'(0),
        SdtrigIcount:             bit'(0),
        SdtrigEtrigger:           bit'(0),
        SdtrigItrigger:           bit'(0),
        SdtrigNrTriggers:         int'(4),
        SdtrigTriggerChaining:    bit'(0),
        SdtrigSupportedActions:   2'b01,
        SdtrigSupportedMatch:     10'b00_0000_0001,
        SdtrigSupportTextra:      bit'(0),

        NrPMPEntries:             unsigned'(0),
        PMPCfgRstVal:             {64{64'h0}},
        PMPAddrRstVal:            {64{64'h0}},
        PMPEntryReadOnly:         64'd0,
        PMPNapotEn:               bit'(0),

        NrNonIdempotentRules:     unsigned'(4),
        NonIdempotentAddrBase:    1024'({64'h1000_1000, 64'h1000_0000, 64'h0C00_0000, 64'h0200_0000}),
        NonIdempotentLength:      1024'({64'h0000_1000, 64'h0000_1000, 64'h0400_0000, 64'h000C_0000}),
        NrExecuteRegionRules:     unsigned'(3),
        ExecuteRegionAddrBase:    1024'({64'h8000_0000, 64'h0001_0000, 64'h0000_0000}),
        ExecuteRegionLength:      1024'({64'h0100_0000, 64'h0000_1000, 64'h0000_1000}),
        NrCachedRegionRules:      unsigned'(1),
        CachedRegionAddrBase:     1024'({64'h8000_0000}),
        CachedRegionLength:       1024'({64'h0100_0000}),
        NrBufferableRegionRules:  unsigned'(0),
        BufferableRegionAddrBase: 1024'({64'b0}),
        BufferableRegionLength:   1024'({64'b0}),

        MemSubsystem:             config_pkg::MEM_HPDCACHE_AXI,
        CacheWritePolicy:         config_pkg::CACHE_WT,
        IcacheByteSize:           unsigned'(16384),
        IcacheSetAssoc:           unsigned'(4),
        IcacheLineWidth:          unsigned'(512),
        DcacheByteSize:           unsigned'(16384),
        DcacheSetAssoc:           unsigned'(4),
        DcacheLineWidth:          unsigned'(512),
        DcacheIdWidth:            int'(3),
        DcacheFlushOnFence:       bit'(1),
        DcacheFlushOnFenceI:      bit'(0),
        DcacheInvalidateOnFlush:  bit'(1),
        DcacheEccEnable:          bit'(0),
        DcacheEccScrubberEnable:  bit'(0),
        WtDcacheWbufDepth:        int'(8),

        AxiAddrWidth:             unsigned'(CVA6ConfigAxiAddrWidth),
        AxiDataWidth:             unsigned'(CVA6ConfigAxiDataWidth),
        AxiIdWidth:               unsigned'(CVA6ConfigAxiIdWidth),
        AxiUserWidth:             unsigned'(CVA6ConfigDataUserWidth),
        AxiBurstWriteEn:          bit'(0),
        DataUserEn:               bit'(1),
        FetchUserEn:              bit'(1),
        FetchUserWidth:           unsigned'(`XLEN),

        InstrTlbEntries:          int'(2),
        DataTlbEntries:           int'(2),
        UseSharedTlb:             bit'(1),
        SharedTlbDepth:           int'(64),
        SvnapotEn:                bit'(0),

        DclsEn:                   bit'(0),
        DclsDelay:                unsigned'(1),
        DclsCommonRegfile:        bit'(0),
        DclsCommonBHT:            bit'(0)
    };

endpackage
