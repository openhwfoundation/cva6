// Copyright 2023 Thales DIS France SAS
//
// Licensed under the Solderpad Hardware Licence, Version 2.0 (the "License");
// you may not use this file except in compliance with the License.
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.0
// You may obtain a copy of the License at https://solderpad.org/licenses/
//
// Original Author: Jean-Roch COULON - Thales

package config_pkg;

  // ---------------
  // Global Config
  // ---------------
  localparam int unsigned ILEN = 32;
  localparam int unsigned NRET = 1;

  /// Memory subsystem between the pipeline and the system bus
  typedef enum logic [1:0] {
    /// No cache: each memory port of the pipeline is an OBI bus
    MEM_OBI = 0,
    /// HPDcache data cache and HPICache instruction cache on an AXI bus
    MEM_HPDCACHE_AXI = 1,
    /// HPDcache data cache and HPICache instruction cache on the L1.5 cache
    /// of OpenPiton (big endian)
    MEM_HPDCACHE_L15 = 2
  } mem_subsystem_e;

  /// Write policy of the data cache
  typedef enum logic [1:0] {
    /// Write-through: every store is forwarded to memory
    CACHE_WT = 0,
    /// Write-back: stores stay in the cache until the line is evicted
    CACHE_WB = 1,
    /// Both, chosen per access from the PMA write policy hint
    CACHE_WT_WB = 2
  } cache_write_policy_e;

  /// Branch predictor parameter
  typedef enum logic {
    BHT = 0,  // Bimodal predictor
    PH_BHT = 1  // Private History Bimodal predictor
  } bp_type_t;

  /// Data and Address length
  typedef enum logic [3:0] {
    ModeOff  = 0,
    ModeSv32 = 1,
    ModeSv39 = 8,
    ModeSv48 = 9,
    ModeSv57 = 10,
    ModeSv64 = 11
  } vm_mode_t;

  /// Coprocessor type parameter
  typedef enum {
    COPRO_NONE,
    COPRO_EXAMPLE
  } copro_type_t;

  localparam NrMaxRules = 16;

  typedef struct packed {
    // General Purpose Register Size (in bits)
    int unsigned                 XLEN;
    // Virtual address Size (in bits)
    int unsigned                 VLEN;
    // Atomic RISC-V extension
    bit                          RVA;
    // Bit manipulation RISC-V extension
    bit                          RVB;
    // Scalar Cryptography RISC-V extension
    bit                          ZKN;
    // Vector RISC-V extension
    bit                          RVV;
    // Compress RISC-V extension
    bit                          RVC;
    // Hypervisor RISC-V extension
    bit                          RVH;
    // Zcb RISC-V extension
    bit                          RVZCB;
    // Zcmp RISC-V extension
    bit                          RVZCMP;
    // Zcmt RISC-V extension
    bit                          RVZCMT;
    // Zicond RISC-V extension
    bit                          RVZiCond;
    // Zicbom RISC-V extension (cache management / CBO)
    bit                          RVZiCbom;
    // Zicntr RISC-V extension
    bit                          RVZicntr;
    // Zifencei RISC-V extension
    bit                          RVZifencei;
    // Zihpm RISC-V extension
    bit                          RVZihpm;
    // Big endian data accesses: mstatus.MBE, SBE and UBE are writable
    bit                          BigEndianEn;
    // Length in bits of the longest custom instruction supported, in the
    // standard 48-bit or 64-bit length encoding: 0 (none), 48 (needs RVC) or
    // 64. Instructions longer than it are illegal.
    int unsigned                 CustomInstrWidth;
    // Floating Point
    bit                          RVF;
    // Floating Point
    bit                          RVD;
    // Non standard 16bits Floating Point extension
    bit                          XF16;
    // Non standard 16bits Floating Point Alt extension
    bit                          XF16ALT;
    // Non standard 8bits Floating Point extension
    bit                          XF8;
    // Non standard Vector Floating Point extension
    bit                          XFVec;
    // Perf counters
    bit                          PerfCounterEn;
    // MMU
    bit                          MmuPresent;
    // Supervisor mode
    bit                          RVS;
    // User mode
    bit                          RVU;
    // Software interrupts are enabled
    bit                          SoftwareInterruptEn;
    // Debug support
    bit                          DebugEn;
    // Base address of the debug module
    logic [63:0]                 DmBaseAddress;
    // Address to jump when halt request
    logic [63:0]                 HaltAddress;
    // Address to jump when exception
    logic [63:0]                 ExceptionAddress;
    // Trigger Module Sdtrig Extension
    bit                          Sdtrig;
    bit                          SdtrigMcontrol6;
    bit                          SdtrigMcontrol6ExecAddr;
    bit                          SdtrigMcontrol6ExecData;
    bit                          SdtrigMcontrol6Store;
    bit                          SdtrigMcontrol6LoadAddr;
    bit                          SdtrigMcontrol6LoadData;
    bit                          SdtrigIcount;
    bit                          SdtrigEtrigger;
    bit                          SdtrigItrigger;
    int                          SdtrigNrTriggers;
    bit                          SdtrigTriggerChaining;
    logic [1:0]                  SdtrigSupportedActions;
    logic [9:0]                  SdtrigSupportedMatch;
    bit                          SdtrigSupportTextra;
    // Tval Support Enable
    bit                          TvalEn;
    // MTVEC CSR supports only direct mode
    bit                          DirectVecOnly;
    // PMP entries number
    int unsigned                 NrPMPEntries;
    // PMP CSR configuration reset values
    logic [63:0][63:0]           PMPCfgRstVal;
    // PMP CSR address reset values
    logic [63:0][63:0]           PMPAddrRstVal;
    // PMP CSR read-only bits
    bit [63:0]                   PMPEntryReadOnly;
    // PMP NA4 and NAPOT mode enable
    bit                          PMPNapotEn;
    // Number of PMA non-idempotent regions. A load from one waits to be
    // non-speculative. The fetch is speculative: no execute region may
    // overlap a non-idempotent one.
    int unsigned                 NrNonIdempotentRules;
    // PMA NonIdempotent region base address
    logic [NrMaxRules-1:0][63:0] NonIdempotentAddrBase;
    // PMA NonIdempotent region length
    logic [NrMaxRules-1:0][63:0] NonIdempotentLength;
    // PMA regions with execute rules number
    int unsigned                 NrExecuteRegionRules;
    // PMA Execute region base address
    logic [NrMaxRules-1:0][63:0] ExecuteRegionAddrBase;
    // PMA Execute region address base
    logic [NrMaxRules-1:0][63:0] ExecuteRegionLength;
    // PMA regions with cache rules number
    int unsigned                 NrCachedRegionRules;
    // PMA cache region base address
    logic [NrMaxRules-1:0][63:0] CachedRegionAddrBase;
    // PMA cache region rules
    logic [NrMaxRules-1:0][63:0] CachedRegionLength;
    // PMA regions with bufferable rules number
    int unsigned                 NrBufferableRegionRules;
    // PMA bufferable region base address
    logic [NrMaxRules-1:0][63:0] BufferableRegionAddrBase;
    // PMA bufferable region length
    logic [NrMaxRules-1:0][63:0] BufferableRegionLength;
    // CV-X-IF coprocessor interface enable
    bit                          CvxifEn;
    // Coprocessor type
    copro_type_t                 CoproType;
    // AXI address width
    int unsigned                 AxiAddrWidth;
    // AXI data width
    int unsigned                 AxiDataWidth;
    // AXI ID width
    int unsigned                 AxiIdWidth;
    // AXI User width
    int unsigned                 AxiUserWidth;
    // AXI burst in write
    bit                          AxiBurstWriteEn;
    // Instruction cache size (in bytes)
    int unsigned                 IcacheByteSize;
    // Instruction cache associativity (number of ways)
    int unsigned                 IcacheSetAssoc;
    // Instruction cache line width
    int unsigned                 IcacheLineWidth;
    // Write policy of the data cache
    cache_write_policy_e         CacheWritePolicy;
    // Data cache ID
    int unsigned                 DcacheIdWidth;
    // Data cache size (in bytes)
    int unsigned                 DcacheByteSize;
    // Data cache associativity (number of ways)
    int unsigned                 DcacheSetAssoc;
    // Data cache line width
    int unsigned                 DcacheLineWidth;
    // three configurations for cache coherency after flush:
    // DcacheFlushOnFence causes dcache flush for every fence instruction
    // DcacheFlushOnFenceI causes dcache flush for every fence.I instruction
    // DcacheInvalidateOnFlush causes dcache to also be invalidated when flushed
    bit                          DcacheFlushOnFence;
    bit                          DcacheFlushOnFenceI;
    bit                          DcacheInvalidateOnFlush;
    // Is Error Detection and Correction enabled in the L1D ?
    bit                          DcacheEccEnable;
    // Is Error Detection and Correction scrubber integrated in the L1D ?
    bit                          DcacheEccScrubberEnable;
    // User field on data bus enable
    bit                          DataUserEn;
    // Write-through data cache write buffer depth
    int unsigned                 WtDcacheWbufDepth;
    // User field on fetch bus enable
    bit                          FetchUserEn;
    // Width of fetch user field
    int unsigned                 FetchUserWidth;
    // Is FPGA optimization of CV32A6 for Xilinx and Altera
    bit                          FpgaEn;
    // Is FPGA optimization for Altera FPGA
    bit                          FpgaAlteraEn;
    // Is Techno Cut instantiated
    bit                          TechnoCut;
    // Enable superscalar* with 2 issue ports and 2 commit ports.
    bit                          SuperscalarEn;
    // Enable ALU-ALU bypass (superscalar mode only)
    bit                          ALUBypass;
    // Number of commit ports. Forced to 2 if SuperscalarEn.
    int unsigned                 NrCommitPorts;
    // Load cycle latency number
    int unsigned                 NrLoadPipeRegs;
    // Store cycle latency number
    int unsigned                 NrStorePipeRegs;
    // Scoreboard length
    int unsigned                 NrScoreboardEntries;
    // Load buffer entry buffer
    int unsigned                 NrLoadBufEntries;
    // Maximum number of outstanding stores
    int unsigned                 MaxOutstandingStores;
    // Return address stack entries, at least 1. Calls nested deeper than
    // RASDepth overwrite the oldest return addresses.
    int unsigned                 RASDepth;
    // Predicted taken instructions the instruction queue holds at once, one
    // target address each: from 1 to the depth of the queue. While all are
    // used, the next predicted taken instruction waits.
    int unsigned                 InstrQueueTargetEntries;
    // Return address stack checkpoints: 0 or a power of 2 from 2. Each call
    // or return not yet resolved holds one, used to restore the stack if it
    // is mispredicted; while none is free, the next call or return waits.
    // With 0, the stack is not restored after a misprediction.
    int unsigned                 RASCkptEntries;
    // Branch target buffer entries
    int unsigned                 BTBEntries;
    // Branch predictor type
    bp_type_t                    BPType;
    // Branch history entries
    int unsigned                 BHTEntries;
    // Branch history bits
    int unsigned                 BHTHist;
    // MMU instruction TLB entries
    int unsigned                 InstrTlbEntries;
    // MMU data TLB entries
    int unsigned                 DataTlbEntries;
    // MMU option to use shared TLB
    bit unsigned                 UseSharedTlb;
    // MMU depth of shared TLB
    int unsigned                 SharedTlbDepth;
    // Option to enable Svnapot extension
    bit                          SvnapotEn;
    // Memory subsystem between the pipeline and the system bus
    mem_subsystem_e              MemSubsystem;
    // Depth of the store buffer FIFO tracking the stores granted but not yet
    // acknowledged, so that a colliding load waits for them. 0 disables the
    // tracking, which is only safe when nothing buffers the accesses between
    // the store bus and the memory.
    int unsigned                 NrStoreInFlight;
    // DCLS parameters
    bit                          DclsEn;
    // Number of cycles o
    int unsigned                 DclsDelay;
    bit                          DclsCommonRegfile;
    // With DclsEn, one branch predictor of the frontend (BHT, BTB, RAS) is
    // shared by the two cores: the main core drives it, the shadow core
    // receives its outputs DclsDelay cycles later.
    bit                          DclsCommonBP;
  } cva6_user_cfg_t;

  typedef struct packed {
    int unsigned XLEN;
    int unsigned VLEN;
    int unsigned PLEN;
    int unsigned GPLEN;
    bit IS_XLEN32;
    bit IS_XLEN64;
    int unsigned XLEN_ALIGN_BYTES;
    int unsigned ASID_WIDTH;
    int unsigned VMID_WIDTH;

    bit FpgaEn;
    bit FpgaAlteraEn;
    bit TechnoCut;

    bit          SuperscalarEn;
    int unsigned NrCommitPorts;
    int unsigned NrIssuePorts;
    bit          SpeculativeSb;

    int unsigned NrALUs;
    bit          ALUBypass;

    int unsigned NrLoadPipeRegs;
    int unsigned NrStorePipeRegs;
    /// AXI parameters.
    int unsigned AxiAddrWidth;
    int unsigned AxiDataWidth;
    int unsigned AxiIdWidth;
    int unsigned AxiUserWidth;
    int unsigned MEM_TID_WIDTH;
    int unsigned NrLoadBufEntries;
    bit          RVF;
    bit          RVD;
    bit          XF16;
    bit          XF16ALT;
    bit          XF8;
    bit          RVA;
    bit          RVB;
    bit          ZKN;
    bit          RVV;
    bit          RVC;
    bit          RVH;
    bit          RVZCB;
    bit          RVZCMP;
    bit          RVZCMT;
    bit          XFVec;
    bit          CvxifEn;
    copro_type_t CoproType;
    bit          RVZiCond;
    bit          RVZiCbom;
    bit          RVZicntr;
    bit          RVZifencei;
    bit          RVZihpm;
    bit          BigEndianEn;
    int unsigned CustomInstrWidth;

    int unsigned NR_SB_ENTRIES;
    int unsigned TRANS_ID_BITS;

    bit          FpPresent;
    bit          NSX;
    int unsigned FLen;
    bit          RVFVec;
    bit          XF16Vec;
    bit          XF16ALTVec;
    bit          XF8Vec;
    int unsigned NrRgprPorts;
    int unsigned NrWbPorts;
    bit          PerfCounterEn;
    bit          MmuPresent;
    bit          RVS;                  //Supervisor mode
    bit          RVU;                  //User mode
    bit          SoftwareInterruptEn;

    logic [63:0] HaltAddress;
    logic [63:0] ExceptionAddress;
    int unsigned RASDepth;
    // Checkpoints of the return address stack, taken at each push and pop
    // and restored on a misprediction. 0 without return address stack.
    int unsigned RASCkptEntries;
    // Width of a return address stack checkpoint id
    int unsigned RAS_CKPT_ID_BITS;
    int unsigned BTBEntries;
    // BTB entries sharing a row, selected by the PC bits below the row index
    int unsigned BTBElmtPerFetchAddr;
    bp_type_t    BPType;
    int unsigned BHTEntries;
    // BHT entries sharing a row, selected by the PC bits below the row index
    int unsigned BHTElmtPerFetchAddr;
    int unsigned BHTHist;
    int unsigned InstrTlbEntries;
    int unsigned DataTlbEntries;
    bit unsigned UseSharedTlb;
    bit SvnapotEn;
    int unsigned SharedTlbDepth;
    int unsigned VpnLen;
    int unsigned PtLevels;

    logic [63:0] DmBaseAddress;
    // Trigger Module Sdtrig Extension
    bit Sdtrig;
    bit SdtrigMcontrol6;
    bit SdtrigMcontrol6ExecAddr;
    bit SdtrigMcontrol6ExecData;
    bit SdtrigMcontrol6Store;
    bit SdtrigMcontrol6LoadAddr;
    bit SdtrigMcontrol6LoadData;
    bit SdtrigIcount;
    bit SdtrigEtrigger;
    bit SdtrigItrigger;
    int SdtrigNrTriggers;
    bit SdtrigTriggerChaining;
    logic [1:0] SdtrigSupportedActions;
    logic [9:0] SdtrigSupportedMatch;
    bit SdtrigSupportTextra;
    bit TvalEn;
    bit DirectVecOnly;
    int unsigned NrPMPEntries;
    logic [63:0][63:0] PMPCfgRstVal;
    logic [63:0][63:0] PMPAddrRstVal;
    bit [63:0] PMPEntryReadOnly;
    bit PMPNapotEn;
    int unsigned NrNonIdempotentRules;
    logic [NrMaxRules-1:0][63:0] NonIdempotentAddrBase;
    logic [NrMaxRules-1:0][63:0] NonIdempotentLength;
    int unsigned NrExecuteRegionRules;
    logic [NrMaxRules-1:0][63:0] ExecuteRegionAddrBase;
    logic [NrMaxRules-1:0][63:0] ExecuteRegionLength;
    int unsigned NrCachedRegionRules;
    logic [NrMaxRules-1:0][63:0] CachedRegionAddrBase;
    logic [NrMaxRules-1:0][63:0] CachedRegionLength;
    int unsigned NrBufferableRegionRules;
    logic [NrMaxRules-1:0][63:0] BufferableRegionAddrBase;
    logic [NrMaxRules-1:0][63:0] BufferableRegionLength;
    int unsigned MaxOutstandingStores;
    bit DebugEn;
    // A non-idempotent region is defined: a load from one waits to be
    // non-speculative. The fetch does not check it: every execute region
    // must be idempotent.
    bit NonIdemPotenceEn;
    bit AxiBurstWriteEn;

    int unsigned ICACHE_SET_ASSOC;
    int unsigned ICACHE_SET_ASSOC_WIDTH;
    int unsigned ICACHE_INDEX_WIDTH;
    int unsigned ICACHE_TAG_WIDTH;
    int unsigned ICACHE_LINE_WIDTH;
    int unsigned ICACHE_USER_LINE_WIDTH;
    cache_write_policy_e CacheWritePolicy;
    int unsigned DcacheIdWidth;
    int unsigned DCACHE_SET_ASSOC;
    int unsigned DCACHE_SET_ASSOC_WIDTH;
    int unsigned DCACHE_INDEX_WIDTH;
    int unsigned DCACHE_TAG_WIDTH;
    int unsigned DCACHE_LINE_WIDTH;
    int unsigned DCACHE_USER_LINE_WIDTH;
    int unsigned DCACHE_USER_WIDTH;
    int unsigned DCACHE_OFFSET_WIDTH;
    int unsigned DCACHE_NUM_WORDS;

    bit DcacheFlushOnFence;
    bit DcacheFlushOnFenceI;
    bit DcacheInvalidateOnFlush;
    bit DcacheEccEnable;
    bit DcacheEccScrubberEnable;

    bit          DATA_USER_EN;
    int unsigned WtDcacheWbufDepth;
    int unsigned FETCH_USER_WIDTH;
    bit          FETCH_USER_EN;
    bit          AXI_USER_EN;

    // The fetch port is virtually indexed (YPB P2P-VIPT, index then tag
    // phase); else physical, one request phase, responses in order
    bit          FetchVipt;
    // Width in bits of a fetch block
    int unsigned FETCH_WIDTH;
    // Address bits of a byte within a fetch block
    int unsigned FETCH_ALIGN_BITS;
    // Width in bits of the longest instruction, may exceed FETCH_WIDTH
    int unsigned MAX_INSTR_WIDTH;
    // Width in bits of a fragment, the shortest instruction and the
    // alignment of every instruction: 16 with C, 32 without
    int unsigned MIN_INSTR_WIDTH;
    // Address bits of a byte within a fragment
    int unsigned FRAGMENT_OFFSET_BITS;
    // Fragments of a fetch block
    int unsigned FETCH_FRAGMENTS;
    // Address bits of a fragment within a fetch block
    int unsigned FETCH_FRAGMENT_BITS;
    // Fragments of the longest instruction
    int unsigned MAX_INSTR_FRAGMENTS;
    // Width of the instruction size carried down the pipeline, encoded as its
    // number of fragments minus one. At least 1: when every instruction is a
    // single fragment, it is a constant 0 that synthesis removes.
    int unsigned INSTR_FRAGSIZE_BITS;
    // Instructions the realigner extracts per cycle, and BHT/BTB entries read
    // per cycle
    int unsigned NrInstrRealignPort;
    // Fetch blocks the realigner holds at most: the blocks an instruction
    // can span, and at least two
    int unsigned INSTR_REALIGN_BLOCKS;
    // Block slots of the realigner and of the row store of the branch
    // predictor, indexed by the block address: the power of two at or above
    // INSTR_REALIGN_BLOCKS
    int unsigned INSTR_REALIGN_SLOTS;
    int unsigned INSTR_QUEUE_FIFO_DEPTH;
    int unsigned InstrQueueTargetEntries;
    // Instructions pushed into the instruction queue per cycle, at most
    // NrInstrRealignPort: the realigner may present more than the queue takes
    int unsigned NrInstrQueuePushPort;

    int unsigned ModeW;
    int unsigned ASIDW;
    int unsigned VMIDW;
    int unsigned PPNW;
    int unsigned GPPNW;
    vm_mode_t MODE_SV;
    int unsigned SV;
    int unsigned SVX;

    int unsigned X_NUM_RS;
    int unsigned X_ID_WIDTH;
    int unsigned X_RFR_WIDTH;
    int unsigned X_RFW_WIDTH;
    int unsigned X_NUM_HARTS;
    int unsigned X_HARTID_WIDTH;
    int unsigned X_DUALREAD;
    int unsigned X_DUALWRITE;
    int unsigned X_ISSUE_REGISTER_SPLIT;

    int unsigned IdWidth;

    obi_pkg::obi_cfg_t ObiFetchbusCfg;
    obi_pkg::obi_cfg_t ObiStorebusCfg;
    obi_pkg::obi_cfg_t ObiAmobusCfg;
    obi_pkg::obi_cfg_t ObiLoadbusCfg;
    obi_pkg::obi_cfg_t ObiMmuPtwbusCfg;
    obi_pkg::obi_cfg_t ObiZcmtbusCfg;

    mem_subsystem_e MemSubsystem;
    // A store is complete when its request is granted, without waiting for
    // a response
    bit StoreAckOnGrant;
    // Load requests have two address phases: a first phase (s0) and the
    // physical one (s1) the next cycle
    bit TwoPhaseReq;
    int unsigned NrStoreInFlight;

    bit DclsEn;
    int unsigned DclsDelay;
    bit DclsCommonRegfile;
    bit DclsCommonBP;
    bit DclsCommonModules;
  } cva6_cfg_t;

  /// Empty configuration to sanity check proper parameter passing. Whenever
  /// you develop a module that resides within the core, assign this constant.
  localparam cva6_cfg_t cva6_cfg_empty = cva6_cfg_t'(0);

  function automatic logic range_check(logic [63:0] base, logic [63:0] len, logic [63:0] address);
    // if len is a power of two, and base is properly aligned, this check could be simplified
    // Extend base by one bit to prevent an overflow.
    return (address >= base) && (({1'b0, address}) < (65'(base) + len));
  endfunction : range_check

  // Bufferable attribute of the memory interface (OBI memtype[0], AXI AxCACHE[0]):
  // a cacheable bufferable region is write-back, a cacheable non-bufferable one
  // write-through, a non-cacheable bufferable one accepts writes acknowledged
  // before they reach their destination.
  function automatic logic is_inside_bufferable_regions(cva6_cfg_t Cfg, logic [63:0] address);
    automatic logic [NrMaxRules-1:0] pass;
    pass = '0;
    for (int unsigned k = 0; k < Cfg.NrBufferableRegionRules; k++) begin
      pass[k] =
          range_check(Cfg.BufferableRegionAddrBase[k], Cfg.BufferableRegionLength[k], address);
    end
    return |pass;
  endfunction : is_inside_bufferable_regions

  // The region [base, base+len) lies inside a single bufferable region.
  function automatic logic is_region_inside_bufferable_regions(cva6_cfg_t Cfg, logic [63:0] base,
                                                               logic [63:0] len);
    automatic logic [NrMaxRules-1:0] pass;
    pass = '0;
    for (int unsigned k = 0; k < Cfg.NrBufferableRegionRules; k++) begin
      pass[k] = (base >= Cfg.BufferableRegionAddrBase[k]) &&
          ((65'(base) + len) <= (65'(Cfg.BufferableRegionAddrBase[k]) + Cfg.BufferableRegionLength[k]));
    end
    return |pass;
  endfunction : is_region_inside_bufferable_regions

  function automatic logic is_inside_nonidempotent_regions(cva6_cfg_t Cfg, logic [63:0] address);
    logic [NrMaxRules-1:0] pass;
    pass = '0;
    for (int unsigned k = 0; k < Cfg.NrNonIdempotentRules; k++) begin
      pass[k] = range_check(Cfg.NonIdempotentAddrBase[k], Cfg.NonIdempotentLength[k], address);
    end
    return |pass;
  endfunction : is_inside_nonidempotent_regions

  // The region [base, base+len) overlaps a non-idempotent region.
  function automatic logic is_region_overlapping_nonidempotent_regions(
      cva6_cfg_t Cfg, logic [63:0] base, logic [63:0] len);
    automatic logic [NrMaxRules-1:0] pass;
    pass = '0;
    for (int unsigned k = 0; k < Cfg.NrNonIdempotentRules; k++) begin
      pass[k] = (len != 0) && (Cfg.NonIdempotentLength[k] != 0) &&
          (65'(base) < 65'(Cfg.NonIdempotentAddrBase[k]) + Cfg.NonIdempotentLength[k]) &&
          (65'(Cfg.NonIdempotentAddrBase[k]) < 65'(base) + len);
    end
    return |pass;
  endfunction : is_region_overlapping_nonidempotent_regions

  function automatic logic is_inside_execute_regions(cva6_cfg_t Cfg, logic [63:0] address);
    // if we don't specify any region we assume everything is accessible
    logic [NrMaxRules-1:0] pass;
    if (Cfg.NrExecuteRegionRules != 0) begin
      pass = '0;
      for (int unsigned k = 0; k < Cfg.NrExecuteRegionRules; k++) begin
        pass[k] = range_check(Cfg.ExecuteRegionAddrBase[k], Cfg.ExecuteRegionLength[k], address);
      end
      return |pass;
    end else begin
      return 1;
    end
  endfunction : is_inside_execute_regions

  function automatic logic is_inside_cacheable_regions(cva6_cfg_t Cfg, logic [63:0] address);
    automatic logic [NrMaxRules-1:0] pass;
    pass = '0;
    for (int unsigned k = 0; k < Cfg.NrCachedRegionRules; k++) begin
      pass[k] = range_check(Cfg.CachedRegionAddrBase[k], Cfg.CachedRegionLength[k], address);
    end
    return |pass;
  endfunction : is_inside_cacheable_regions

endpackage
