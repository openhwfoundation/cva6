// Copyright 2026 Thales DIS France SAS
//
// Licensed under the Solderpad Hardware Licence, Version 2.0 (the "License");
// you may not use this file except in compliance with the License.
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.0
// You may obtain a copy of the License at https://solderpad.org/licenses/
//
// Contributors:
//   Yannick Casamatta, Thales - Original Author
//
// Types of the branch prediction of the frontend: the prediction carried by
// an instruction, the resolution from the branch unit, and the input and
// output structs of frontend_predictor. Macros rather than package types, so
// that the pipeline and, with DclsCommonBP, cva6_top (dcls_common_bp)
// declare the same structs from the same CVA6Cfg.

`ifndef BP_TYPES_SVH
`define BP_TYPES_SVH

// Prediction of an instruction, carried down to the branch unit
`define BRANCHPREDICT_SBE_T(Cfg) \
  struct packed { \
    logic valid;  /* valid control flow prediction */ \
    ariane_pkg::cf_t cf;  /* type of control flow prediction */ \
    logic [Cfg.VLEN-1:0] predict_address;  /* target address at which to jump, or not */ \
    /* RAS checkpoint this instruction restores if it is mispredicted: */ \
    /* the last push or pop before it, or its own push or pop for a call */ \
    /* or a return */ \
    logic ras_checkpoint_valid; \
    logic [Cfg.RAS_CKPT_ID_BITS-1:0] ras_checkpoint_id; \
  }

// Resolution of a control flow instruction, from the branch unit
`define BP_RESOLVE_T(Cfg) \
  struct packed { \
    logic valid;  /* prediction with all its values is valid */ \
    logic [Cfg.VLEN-1:0] pc;  /* PC of predict or mis-predict */ \
    logic [Cfg.VLEN-1:0] target_address;  /* target address at which to jump, or not */ \
    logic is_mispredict;  /* set if this was a mis-predict */ \
    logic is_taken;  /* branch is taken */ \
    ariane_pkg::cf_t cf_type;  /* Type of control flow change */ \
    /* Checkpoint of the return address stack of the resolved instruction */ \
    logic ras_checkpoint_valid; \
    logic [Cfg.RAS_CKPT_ID_BITS-1:0] ras_checkpoint_id; \
  }

// Inputs of the branch predictor (frontend_predictor) from the frontend of
// a core
`define BP_INPUTS_T(Cfg, bp_resolve_t) \
  struct packed { \
    /* Both blocks: flush of the predictors, resolved branches */ \
    logic flush_predictors; \
    logic debug_mode; \
    bp_resolve_t resolved_branch; \
    /* Tables (frontend_bp_tables): fetch block in flight, its row is read; */ \
    /* block accepted by the realigner, its row is stored */ \
    logic [Cfg.VLEN-1:0] lookup_addr; \
    logic push_valid; \
    logic [Cfg.VLEN-1:0] push_addr; \
    /* Realigned instructions, their pre-decode */ \
    logic [Cfg.NrInstrRealignPort-1:0] valid; \
    logic [Cfg.NrInstrRealignPort:0][Cfg.VLEN-1:0] addr; \
    logic [Cfg.NrInstrRealignPort-1:0] is_branch; \
    logic [Cfg.NrInstrRealignPort-1:0] is_jump; \
    logic [Cfg.NrInstrRealignPort-1:0] is_jalr; \
    logic [Cfg.NrInstrRealignPort-1:0] is_return; \
    logic [Cfg.NrInstrRealignPort-1:0] is_call; \
    logic [Cfg.NrInstrRealignPort-1:0][Cfg.VLEN-1:0] imm; \
    /* Dispatch: instructions pushed, held redirection, flush */ \
    logic [Cfg.NrInstrRealignPort-1:0] committed; \
    logic hold_redirect; \
    logic flush; \
  }

// Outputs of the branch predictor (frontend_predictor) to the frontend of a
// core
`define BP_OUTPUTS_T(Cfg, branchpredict_sbe_t) \
  struct packed { \
    /* Prediction (frontend_bp): RAS, prediction per port, redirection */ \
    logic [Cfg.NrInstrRealignPort-1:0] ras_operation; \
    logic ras_checkpoint_full; \
    logic [Cfg.NrInstrRealignPort-1:0] ras_checkpoint_valid; \
    logic [Cfg.NrInstrRealignPort-1:0][Cfg.RAS_CKPT_ID_BITS-1:0] ras_checkpoint_id; \
    branchpredict_sbe_t [Cfg.NrInstrRealignPort-1:0] branch_predict; \
    logic redirect; \
    logic [Cfg.VLEN-1:0] predict_address; \
  }

`endif  // BP_TYPES_SVH
