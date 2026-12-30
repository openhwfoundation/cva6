// Copyright 2021 Thales DIS design services SAS
// Copyright 2026 Thales France
//
// Licensed under the Solderpad Hardware Licence, Version 2.0 (the "License");
// you may not use this file except in compliance with the License.
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.0
// You may obtain a copy of the License at https://solderpad.org/licenses/
//
// Original Author: Jean-Roch COULON - Thales
// Maintainer: Jonathan Balkind
// Description: CVA6 configuration of the OpenPiton tile: RV64GC, Sv39, the
//              HPDcache write-through on the native OpenPiton L1.5 interface
//              (MEM_HPDCACHE_L15).

package cva6_config_pkg;

  localparam CVA6ConfigXlen = 64;

  localparam CVA6ConfigRvfiTrace = 1;

  //  The memory port is the OpenPiton L1.5, not AXI, but these widths size the
  //  memory interface of the caches:
  //  - AxiDataWidth: the L1.5 returns a whole D$ line in one response, so it
  //    is DcacheLineWidth (the cache subsystem checks it).
  //  - AxiIdWidth - 1: width of the HPDcache memory IDs, 4 bits for the 8
  //    write buffer entries.
  localparam CVA6ConfigAxiIdWidth = 5;
  localparam CVA6ConfigAxiAddrWidth = 64;
  localparam CVA6ConfigAxiDataWidth = 128;
  localparam CVA6ConfigDataUserWidth = CVA6ConfigXlen;

  localparam config_pkg::cva6_user_cfg_t cva6_cfg = '{
      XLEN: unsigned'(CVA6ConfigXlen),
      VLEN: unsigned'(64),
      FpgaEn: bit'(0),  // for Xilinx and Altera
      FpgaAlteraEn: bit'(0),  // for Altera (only)
      TechnoCut: bit'(0),
      SuperscalarEn: bit'(0),
      ALUBypass: bit'(0),
      NrCommitPorts: unsigned'(2),
      AxiAddrWidth: unsigned'(CVA6ConfigAxiAddrWidth),
      AxiDataWidth: unsigned'(CVA6ConfigAxiDataWidth),
      AxiIdWidth: unsigned'(CVA6ConfigAxiIdWidth),
      AxiUserWidth: unsigned'(CVA6ConfigDataUserWidth),
      NrLoadBufEntries: unsigned'(2),
      RVF: bit'(1),
      RVD: bit'(1),
      XF16: bit'(0),
      XF16ALT: bit'(0),
      XF8: bit'(0),
      RVA: bit'(1),
      RVB: bit'(0),
      ZKN: bit'(0),
      RVV: bit'(0),
      RVC: bit'(1),
      RVH: bit'(0),
      RVZCB: bit'(0),
      RVZCMP: bit'(0),
      RVZCMT: bit'(0),
      XFVec: bit'(0),
      CvxifEn: bit'(0),
      CoproType: config_pkg::COPRO_NONE,
      RVZiCond: bit'(0),
      RVZiCbom: bit'(0),
      RVZicntr: bit'(1),
      RVZifencei: bit'(1),
      RVZihpm: bit'(1),
      SstcEn: bit'(0),
      BigEndianEn: bit'(0),
      CustomInstrWidth: unsigned'(0),
      NrScoreboardEntries: unsigned'(8),
      PerfCounterEn: bit'(1),
      MmuPresent: bit'(1),
      RVS: bit'(1),
      RVU: bit'(1),
      SoftwareInterruptEn: bit'(1),
      HaltAddress: 64'h800,
      ExceptionAddress: 64'h810,
      RASDepth: unsigned'(2),
      InstrQueueTargetEntries: unsigned'(2),
      BTBEntries: unsigned'(32),
      BPType: config_pkg::BHT,
      BHTEntries: unsigned'(128),
      BHTHist: unsigned'(3),
      DmBaseAddress: 64'h0,
      Sdtrig: bit'(0),
      SdtrigMcontrol6: bit'(0),
      SdtrigMcontrol6ExecAddr: bit'(0),
      SdtrigMcontrol6ExecData: bit'(0),
      SdtrigMcontrol6Store: bit'(0),
      SdtrigMcontrol6LoadAddr: bit'(0),
      SdtrigMcontrol6LoadData: bit'(0),
      SdtrigIcount: bit'(0),
      SdtrigEtrigger: bit'(0),
      SdtrigItrigger: bit'(0),
      SdtrigNrTriggers: int'(4),
      SdtrigTriggerChaining: bit'(0),
      SdtrigSupportedActions: 2'b01,
      SdtrigSupportedMatch: 10'b00_0000_0001,
      SdtrigSupportTextra: bit'(0),
      TvalEn: bit'(1),
      DirectVecOnly: bit'(0),
      NrPMPEntries: unsigned'(8),
      PMPCfgRstVal: {64{64'h0}},
      PMPAddrRstVal: {64{64'h0}},
      PMPEntryReadOnly: 64'd0,
      PMPNapotEn: bit'(1),
      Smepmp: bit'(0),
      NrNonIdempotentRules: unsigned'(2),
      NonIdempotentAddrBase: 1024'({64'b0, 64'b0}),
      NonIdempotentLength: 1024'({64'b0, 64'b0}),
      NrExecuteRegionRules: unsigned'(3),
      ExecuteRegionAddrBase: 1024'({64'h8000_0000, 64'h1_0000, 64'h0}),
      ExecuteRegionLength: 1024'({64'h40000000, 64'h10000, 64'h1000}),
      NrCachedRegionRules: unsigned'(1),
      CachedRegionAddrBase: 1024'({64'h8000_0000}),
      CachedRegionLength: 1024'({64'h40000000}),
      NrBufferableRegionRules: unsigned'(0),
      BufferableRegionAddrBase: 1024'({64'b0}),
      BufferableRegionLength: 1024'({64'b0}),
      MaxOutstandingStores: unsigned'(7),
      DebugEn: bit'(1),
      AxiBurstWriteEn: bit'(0),
      IcacheByteSize: unsigned'(16384),
      IcacheSetAssoc: unsigned'(4),
      IcacheLineWidth: unsigned'(256),  // OpenPiton I$ line: an L1.5 fill is 32 B
      CacheWritePolicy: config_pkg::CACHE_WT,
      DcacheByteSize: unsigned'(32768),
      DcacheSetAssoc: unsigned'(8),
      DcacheLineWidth: unsigned'(128),
      DcacheFlushOnFence: bit'(0),
      DcacheFlushOnFenceI: bit'(0),
      DcacheInvalidateOnFlush: bit'(0),
      DcacheEccEnable: bit'(0),
      DcacheEccScrubberEnable: bit'(0),
      DataUserEn: bit'(0),
      WtDcacheWbufDepth: int'(8),
      FetchUserWidth: unsigned'(64),
      FetchUserEn: bit'(0),
      InstrTlbEntries: int'(16),
      DataTlbEntries: int'(16),
      UseSharedTlb: bit'(0),
      SharedTlbDepth: int'(64),
      SvnapotEn: bit'(0),
      NrLoadPipeRegs: int'(1),
      NrStorePipeRegs: int'(0),
      DcacheIdWidth: int'(1),
      MemSubsystem: config_pkg::MEM_HPDCACHE_L15,
      NrStoreInFlight: unsigned'(0),
      DclsEn: bit'(0),
      DclsDelay : unsigned'(1),
      DclsCommonRegfile: bit'(0),
      DclsCommonBP: bit'(0)
  };

endpackage
