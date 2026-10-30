# Module: CVXIF

## Feature: Issue Interface

### Sub-feature: 000_issue_req signals stable

#### Item: 000

* **Requirement location:** https://github.com/openhwgroup/core-v-xif/blob/43dc03563e0c79cc55922f653406a9f122f61e80/docs/source/x_ext.rst
* **Feature Description**
  
  The “instr” and “mode” signals remain stable during an Issue request transaction.
* **Verification Goals**
  
  Check that “mode” and “instr” are stable during an issue transaction (cannot be modified by an instruction when transaction issue is in process)
* **Pass/Fail Criteria:** Assertion
* **Test Type:** Constrained Random
* **Coverage Method:** Assertion Coverage
* **Applicable Cores:** CV32A6_v0.1.0, CV32A6-step2, CV64A6-step3
* **Unique verification tag:** VP_CVXIF_F000_S000_I000
* **Link to Coverage:** 
* **Comments**
  
  *(none)*  
  
### Sub-feature: 001_mode signal value

#### Item: 000

* **Requirement location:** https://github.com/openhwgroup/core-v-xif/blob/43dc03563e0c79cc55922f653406a9f122f61e80/docs/source/x_ext.rst
* **Feature Description**
  
  When issue transaction starts, instruction and current CPU mode are provided
* **Verification Goals**
  
  Check that a mode modification coming from execution of a first instruction is well provided to the following offloaded instruction
* **Pass/Fail Criteria:** Check RM
* **Test Type:** Constrained Random
* **Coverage Method:** Functional Coverage
* **Applicable Cores:** CV32A6_v0.1.0, CV32A6-step2, CV64A6-step3
* **Unique verification tag:** VP_CVXIF_F000_S001_I000
* **Link to Coverage:** 
* **Comments**
  
  *(none)*  
  
#### Item: 001

* **Requirement location:** https://github.com/openhwgroup/core-v-xif/blob/43dc03563e0c79cc55922f653406a9f122f61e80/docs/source/x_ext.rst
* **Feature Description**
  
  Check “mode” signal values.
* **Verification Goals**
  
  Check that mode take a value that the CPU supports : Privilege level (2’b00 = User, 2’b01 = Supervisor, 2’b10 = Reserved,  
   2’b11 = Machine).
* **Pass/Fail Criteria:** NDY (Not Defined Yet)
* **Test Type:** NDY (Not Defined Yet)
* **Coverage Method:** NDY (Not Defined Yet)
* **Applicable Cores:** CV32A6_v0.1.0, CV32A6-step2, CV64A6-step3
* **Unique verification tag:** VP_CVXIF_F000_S001_I001
* **Link to Coverage:** 
* **Comments**
  
  *(none)*  
  
### Sub-feature: 002_rs_valid signal transition order

#### Item: 000

* **Requirement location:** https://github.com/openhwgroup/core-v-xif/blob/43dc03563e0c79cc55922f653406a9f122f61e80/docs/source/x_ext.rst
* **Feature Description**
  
  During a transaction, each bit of “rs_valid” can transition from 0 to 1 but are not allowed to transition back to 0.
* **Verification Goals**
  
  For issue transaction which lasts more than one cycle, check that asserted “rs_valid” signals do not transition back to 0.(for i in [0;2] if rs_valid[i] = 1 then rs_valid[i] → 0 cannot happen)
* **Pass/Fail Criteria:** Assertion
* **Test Type:** Constrained Random
* **Coverage Method:** Assertion Coverage
* **Applicable Cores:** CV32A6_v0.1.0, CV32A6-step2, CV64A6-step3
* **Unique verification tag:** VP_CVXIF_F000_S002_I000
* **Link to Coverage:** 
* **Comments**
  
  *(none)*  
  
### Sub-feature: 003_rs signal value

#### Item: 000

* **Requirement location:** https://github.com/openhwgroup/core-v-xif/blob/43dc03563e0c79cc55922f653406a9f122f61e80/docs/source/x_ext.rst
* **Feature Description**
  
  If XLEN = X_RFR_WIDTH, then rs[X_NUM_RS-1:0] correspond to  rs1 and rs2 CPU registers (and rs3 if X_NUM_RS = 3).
* **Verification Goals**
  
  For every issue transaction check that rs signal correspond to rs1,rs2(rs3) value in CPU register file.
* **Pass/Fail Criteria:** Check RM
* **Test Type:** Constrained Random
* **Coverage Method:** Functional Coverage
* **Applicable Cores:** CV32A6_v0.1.0, CV32A6-step2, CV64A6-step3
* **Unique verification tag:** VP_CVXIF_F000_S003_I000
* **Link to Coverage:** 
* **Comments**
  
  *(none)*  
  
#### Item: 001

* **Requirement location:** https://github.com/openhwgroup/core-v-xif/blob/43dc03563e0c79cc55922f653406a9f122f61e80/docs/source/x_ext.rst
* **Feature Description**
  
  rs signals are only required to be stable during the part of a transaction in which these signals are considered to be valid.
* **Verification Goals**
  
  Check that rs signals are stable when issue_valid==1 && the corresponding bit in rs_valid is 1.
* **Pass/Fail Criteria:** Assertion
* **Test Type:** NDY (Not Defined Yet)
* **Coverage Method:** Assertion Coverage
* **Applicable Cores:** CV32A6_v0.1.0, CV32A6-step2, CV64A6-step3
* **Unique verification tag:** VP_CVXIF_F000_S003_I001
* **Link to Coverage:** 
* **Comments**
  
  *(none)*  
  
#### Item: 002

* **Requirement location:** https://github.com/openhwgroup/core-v-xif/blob/43dc03563e0c79cc55922f653406a9f122f61e80/docs/source/x_ext.rst
* **Feature Description**
  
  If XLEN != X_RFR_WIDTH , then rs[X_NUM_RS-1:0] correspond to even/odd register pair with rs1, rs2, (rs3) are even register and even register is provided in the 32 lower bits of rs signal.
* **Verification Goals**
  
  For every issue transaction check that rs signal correspond to the concatenation of rs1/rs1+1,rs2/rs2+1, (rs3/rs3+1) value in CPU register file and even register is in the 32 lower bits of rs.  
    
  Can't be check XLEN == X_RFR_WIDTH
* **Pass/Fail Criteria:** NDY (Not Defined Yet)
* **Test Type:** NDY (Not Defined Yet)
* **Coverage Method:** NDY (Not Defined Yet)
* **Applicable Cores:** CV32A6_v0.1.0, CV32A6-step2, CV64A6-step3
* **Unique verification tag:** VP_CVXIF_F000_S003_I002
* **Link to Coverage:** 
* **Comments**
  
  *(none)*  
  
### Sub-feature: 004_Default value for unaccepted instruction

#### Item: 000

* **Requirement location:** https://github.com/openhwgroup/core-v-xif/blob/43dc03563e0c79cc55922f653406a9f122f61e80/docs/source/x_ext.rst
* **Feature Description**
  
  If accept == 0 :  
  Writeback == 0; dualwrite == 0; dualread == 0; loadstore == 0; exc = 0.
* **Verification Goals**
  
  Check that for writeback; dualwrite; dualread; loadstore; exc signals if accept == 0 then all those signals are 0.
* **Pass/Fail Criteria:** Assertion
* **Test Type:** Constrained Random
* **Coverage Method:** Assertion Coverage
* **Applicable Cores:** CV32A6_v0.1.0, CV32A6-step2, CV64A6-step3
* **Unique verification tag:** VP_CVXIF_F000_S004_I000
* **Link to Coverage:** 
* **Comments**
  
  *(none)*  
  
### Sub-feature: 005_Illegal Instruction causes

#### Item: 000

* **Requirement location:** https://github.com/openhwgroup/core-v-xif/blob/43dc03563e0c79cc55922f653406a9f122f61e80/docs/source/x_ext.rst
* **Feature Description**
  
  The CPU shall cause an illegal instruction if:  
  - an instruction is considered to be valid by the CPU and accepted by the coprocessor (accept = 1)  
  - neither to be valid by the CPU nor accepted by the coprocessor (accept = 0)
* **Verification Goals**
  
  - CPU causes illegal instruction for instruction accepted by the core and the coprocessor.  
  - CPU causes illegal instruction exception for instruction that are not valid for coprocessor and CPU
* **Pass/Fail Criteria:** Check RM
* **Test Type:** Constrained Random
* **Coverage Method:** Functional Coverage
* **Applicable Cores:** CV32A6_v0.1.0, CV32A6-step2, CV64A6-step3
* **Unique verification tag:** VP_CVXIF_F000_S005_I000
* **Link to Coverage:** 
* **Comments**
  
  *(none)*  
  
### Sub-feature: 006_issue uniqueness

#### Item: 000

* **Requirement location:** https://github.com/openhwgroup/core-v-xif/blob/43dc03563e0c79cc55922f653406a9f122f61e80/docs/source/x_ext.rst
* **Feature Description**
  
  Check for issue id validity.
* **Verification Goals**
  
  Check that the issue interface doesn't issue an "id" that isn't legal to be used (has not fully completed).
* **Pass/Fail Criteria:** Other
* **Test Type:** Constrained Random
* **Coverage Method:** N/A
* **Applicable Cores:** CV32A6_v0.1.0, CV32A6-step2, CV64A6-step3
* **Unique verification tag:** VP_CVXIF_F000_S006_I000
* **Link to Coverage:** 
* **Comments**
  
  *(none)*  
  
### Sub-feature: 007_coprocessor decoding

#### Item: 000

* **Requirement location:** https://github.com/openhwgroup/core-v-xif/blob/43dc03563e0c79cc55922f653406a9f122f61e80/docs/source/x_ext.rst
* **Feature Description**
  
  Accept = 1 if:   
  - coprocessor can handle the instruction based on decoding “instr” and "mode".  
  - “issue_valid” == 1 and required bit(s) of “rs_valid” are 1.
* **Verification Goals**
  
  To be checked in coprocessor.
* **Pass/Fail Criteria:** Check RM
* **Test Type:** Constrained Random
* **Coverage Method:** Functional Coverage
* **Applicable Cores:** CV32A6_v0.1.0, CV32A6-step2, CV64A6-step3
* **Unique verification tag:** VP_CVXIF_F000_S007_I000
* **Link to Coverage:** 
* **Comments**
  
  *(none)*  
  
### Sub-feature: 008_Transaction definition

#### Item: 000

* **Requirement location:** https://github.com/openhwgroup/core-v-xif/blob/43dc03563e0c79cc55922f653406a9f122f61e80/docs/source/x_ext.rst
* **Feature Description**
  
  “issue_resp” signals and “issue_req” signals are accepted when “issue_valid” == “issue_ready” == 1  
  “issue_resp” is valid when "valid==ready==1".  
  “issue_req” is valid when "valid==1"
* **Verification Goals**
  
  The definition of a transaction.   
  Not to be verified.
* **Pass/Fail Criteria:** Other
* **Test Type:** Other
* **Coverage Method:** N/A
* **Applicable Cores:** CV32A6_v0.1.0, CV32A6-step2, CV64A6-step3
* **Unique verification tag:** VP_CVXIF_F000_S008_I000
* **Link to Coverage:** 
* **Comments**
  
  *(none)*  
  
## Feature: Commit Interface

### Sub-feature: 000_commit_valid pulse

#### Item: 000

* **Requirement location:** https://github.com/openhwgroup/core-v-xif/blob/43dc03563e0c79cc55922f653406a9f122f61e80/docs/source/x_ext.rst
* **Feature Description**
  
  The “commit_valid” == 1 exactly one clk cycle for every offloaded  Instruction by the coprocessor (whether accepted or not).
* **Verification Goals**
  
  For every offloaded  instruction, check that commit_valid is asserted exactly one clk cycle ( is a pulse ).
* **Pass/Fail Criteria:** Assertion
* **Test Type:** Constrained Random
* **Coverage Method:** Assertion Coverage
* **Applicable Cores:** CV32A6_v0.1.0, CV32A6-step2, CV64A6-step3
* **Unique verification tag:** VP_CVXIF_F001_S000_I000
* **Link to Coverage:** 
* **Comments**
  
  *(none)*  
  
### Sub-feature: 001_commit transaction uniqueness

#### Item: 000

* **Requirement location:** https://github.com/openhwgroup/core-v-xif/blob/43dc03563e0c79cc55922f653406a9f122f61e80/docs/source/x_ext.rst
* **Feature Description**
  
  There is a unique commit transaction for every issue transaction (unique until an instruction has "fully completed" = its result has been submitted).
* **Verification Goals**
  
  Check that the commit interface doesn't commit an "id" that isn't legal to be used (hasn't been seen in earlier stages, or has not fully completed).
* **Pass/Fail Criteria:** Self-Check
* **Test Type:** Other
* **Coverage Method:** N/A
* **Applicable Cores:** CV32A6_v0.1.0, CV32A6-step2, CV64A6-step3
* **Unique verification tag:** VP_CVXIF_F001_S001_I000
* **Link to Coverage:** 
* **Comments**
  
  *(none)*  
  
### Sub-feature: 002_commit transaction for every issue transaction

#### Item: 000

* **Requirement location:** https://github.com/openhwgroup/core-v-xif/blob/43dc03563e0c79cc55922f653406a9f122f61e80/docs/source/x_ext.rst
* **Feature Description**
  
  - The CPU shall perform a commit transaction for every issue transaction, independent of the accept value of the issue transaction.  
  - For each offloaded and accepted instruction the core is guaranteed to (eventually) signal that such an instruction is either no longer speculative and can be committed (commit_valid is 1 and commit_kill is 0) or that the instruction must be killed (commit_valid is 1 and commit_kill is 1).
* **Verification Goals**
  
  Check that for each issue transaction, the commit transaction is sent at the same clock cycle than the issue transaction, or at any clock cycle after the issue transaction.
* **Pass/Fail Criteria:** Assertion
* **Test Type:** Constrained Random
* **Coverage Method:** Assertion Coverage
* **Applicable Cores:** CV32A6_v0.1.0, CV32A6-step2, CV64A6-step3
* **Unique verification tag:** VP_CVXIF_F001_S002_I000
* **Link to Coverage:** 
* **Comments**
  
  *(none)*  
  
### Sub-feature: 003_Transaction definition

#### Item: 000

* **Requirement location:** https://github.com/openhwgroup/core-v-xif/blob/43dc03563e0c79cc55922f653406a9f122f61e80/docs/source/x_ext.rst
* **Feature Description**
  
  The signals in commit are valid when commit_valid is 1.
* **Verification Goals**
  
  The definition of a transaction.  
  Not to be verified.
* **Pass/Fail Criteria:** Other
* **Test Type:** NDY (Not Defined Yet)
* **Coverage Method:** N/A
* **Applicable Cores:** CV32A6_v0.1.0, CV32A6-step2, CV64A6-step3
* **Unique verification tag:** VP_CVXIF_F001_S003_I000
* **Link to Coverage:** 
* **Comments**
  
  *(none)*  
  
## Feature: Result Interface

### Sub-feature: 000_no speculative result transaction

#### Item: 000

* **Requirement location:** https://github.com/openhwgroup/core-v-xif/blob/43dc03563e0c79cc55922f653406a9f122f61e80/docs/source/x_ext.rst
* **Feature Description**
  
  A coprocessor is not allowed to perform speculative result transactions.
* **Verification Goals**
  
  There is no result transaction for instructions that haven't been committed. Check that Result valid is only asserted for instructions that were committed (commit_valid == 1 && commit_kill == 0).
* **Pass/Fail Criteria:** Other
* **Test Type:** Other
* **Coverage Method:** N/A
* **Applicable Cores:** CV32A6_v0.1.0, CV32A6-step2, CV64A6-step3
* **Unique verification tag:** VP_CVXIF_F002_S000_I000
* **Link to Coverage:** 
* **Comments**
  
  *(none)*  
  
### Sub-feature: 001_out of order result transaction

#### Item: 000

* **Requirement location:** https://github.com/openhwgroup/core-v-xif/blob/43dc03563e0c79cc55922f653406a9f122f61e80/docs/source/x_ext.rst
* **Feature Description**
  
  A coprocessor is allowed to provide results to the core in an out of order fashion.
* **Verification Goals**
  
  Check that the CPU is able to receive the result in an out of order fashion.
* **Pass/Fail Criteria:** Check RM
* **Test Type:** Constrained Random
* **Coverage Method:** Functional Coverage
* **Applicable Cores:** CV32A6_v0.1.0, CV32A6-step2, CV64A6-step3
* **Unique verification tag:** VP_CVXIF_F002_S001_I000
* **Link to Coverage:** 
* **Comments**
  
  *(none)*  
  
### Sub-feature: 002_result transaction uniqueness

#### Item: 000

* **Requirement location:** https://github.com/openhwgroup/core-v-xif/blob/43dc03563e0c79cc55922f653406a9f122f61e80/docs/source/x_ext.rst
* **Feature Description**
  
  Each accepted offloaded (committed and not killed) instruction shall have exactly one result group transaction (even if no data needs to be written back to the CPU’s register file).
* **Verification Goals**
  
  There is an unique result transaction for every accepted and commit instruction.
* **Pass/Fail Criteria:** Other
* **Test Type:** Other
* **Coverage Method:** N/A
* **Applicable Cores:** CV32A6_v0.1.0, CV32A6-step2, CV64A6-step3
* **Unique verification tag:** VP_CVXIF_F002_S002_I000
* **Link to Coverage:** 
* **Comments**
  
  *(none)*  
  
### Sub-feature: 003_result packet stability

#### Item: 000

* **Requirement location:** https://github.com/openhwgroup/core-v-xif/blob/43dc03563e0c79cc55922f653406a9f122f61e80/docs/source/x_ext.rst
* **Feature Description**
  
  The signals in result shall remain stable during a result transaction (except data ...)
* **Verification Goals**
  
  Check that result signals (except data) are stable during result transaction (result_valid==1 jusqu'à valid==ready ==1)
* **Pass/Fail Criteria:** Assertion
* **Test Type:** Constrained Random
* **Coverage Method:** Assertion Coverage
* **Applicable Cores:** CV32A6_v0.1.0, CV32A6-step2, CV64A6-step3
* **Unique verification tag:** VP_CVXIF_F002_S003_I000
* **Link to Coverage:** 
* **Comments**
  
  *(none)*  
  
### Sub-feature: 004_data stability

#### Item: 000

* **Requirement location:** https://github.com/openhwgroup/core-v-xif/blob/43dc03563e0c79cc55922f653406a9f122f61e80/docs/source/x_ext.rst
* **Feature Description**
  
  Data is only required to remain stable during result transactions in which "we" is not 0.
* **Verification Goals**
  
  Check that "data" remains stable when we==1.
* **Pass/Fail Criteria:** Assertion
* **Test Type:** Constrained Random
* **Coverage Method:** Assertion Coverage
* **Applicable Cores:** CV32A6_v0.1.0, CV32A6-step2, CV64A6-step3
* **Unique verification tag:** VP_CVXIF_F002_S004_I000
* **Link to Coverage:** 
* **Comments**
  
  *(none)*  
  
### Sub-feature: 005_synchronous exception

#### Item: 000

* **Requirement location:** https://github.com/openhwgroup/core-v-xif/blob/43dc03563e0c79cc55922f653406a9f122f61e80/docs/source/x_ext.rst
* **Feature Description**
  
  The exc is used to signal synchronous exceptions. A synchronous exception will lead to a trap in CPU unless the corresponding instruction is killed.
* **Verification Goals**
  
  Check that synchronous exception (exc ==1) leads to a trap in the CPU if the instruction is committed.
* **Pass/Fail Criteria:** Check RM
* **Test Type:** Constrained Random
* **Coverage Method:** Functional Coverage
* **Applicable Cores:** CV32A6_v0.1.0, CV32A6-step2, CV64A6-step3
* **Unique verification tag:** VP_CVXIF_F002_S005_I000
* **Link to Coverage:** 
* **Comments**
  
  *(none)*  
  
#### Item: 001

* **Requirement location:** https://github.com/openhwgroup/core-v-xif/blob/43dc03563e0c79cc55922f653406a9f122f61e80/docs/source/x_ext.rst
* **Feature Description**
  
  exccode provides the least significant bits of the exception code bitfield of the mcause CSR.
* **Verification Goals**
  
  Check that exccode signal is the value of the mcause CSR when exc == 1.
* **Pass/Fail Criteria:** NDY (Not Defined Yet)
* **Test Type:** NDY (Not Defined Yet)
* **Coverage Method:** NDY (Not Defined Yet)
* **Applicable Cores:** CV32A6_v0.1.0, CV32A6-step2, CV64A6-step3
* **Unique verification tag:** VP_CVXIF_F002_S005_I001
* **Link to Coverage:** 
* **Comments**
  
  *(none)*  
  
#### Item: 002

* **Requirement location:** https://github.com/openhwgroup/core-v-xif/blob/43dc03563e0c79cc55922f653406a9f122f61e80/docs/source/x_ext.rst
* **Feature Description**
  
  "we" shall be driven to 0 by the coprocessor for synchronous exceptions.
* **Verification Goals**
  
  Check that "we" signal == 0 when exc == 1.
* **Pass/Fail Criteria:** Assertion
* **Test Type:** NDY (Not Defined Yet)
* **Coverage Method:** Assertion Coverage
* **Applicable Cores:** CV32A6_v0.1.0, CV32A6-step2, CV64A6-step3
* **Unique verification tag:** VP_CVXIF_F002_S005_I002
* **Link to Coverage:** 
* **Comments**
  
  *(none)*  
  
### Sub-feature: 006_"we" value when dualwrite

#### Item: 000

* **Requirement location:** https://github.com/openhwgroup/core-v-xif/blob/43dc03563e0c79cc55922f653406a9f122f61e80/docs/source/x_ext.rst
* **Feature Description**
  
  we is 2 bits wide when XLEN = 32 and X_RFW_WIDTH = 64, and 1 bit wide otherwise. If "we" is 2 bits wide, then we[1] is only allowed to be 1 if we[0] is 1 as well (i.e. for dual writeback).
* **Verification Goals**
  
  For dualwrite instruction, check that we[1]==1 is only allowed if we[0] == 1.  
    
  Dualwrite not supported (for now)
* **Pass/Fail Criteria:** Assertion
* **Test Type:** Constrained Random
* **Coverage Method:** Assertion Coverage
* **Applicable Cores:** CV32A6_v0.1.0, CV32A6-step2, CV64A6-step3
* **Unique verification tag:** VP_CVXIF_F002_S006_I000
* **Link to Coverage:** 
* **Comments**
  
  *(none)*  
  
### Sub-feature: 007_proper result transaction

#### Item: 000

* **Requirement location:** https://github.com/openhwgroup/core-v-xif/blob/43dc03563e0c79cc55922f653406a9f122f61e80/docs/source/x_ext.rst
* **Feature Description**
  
  Result transaction starts in the cycle that result_valid = 1 and ends in the cycle that both result_valid == result_ready == 1.
* **Verification Goals**
  
  Check that result transaction ends properly.
* **Pass/Fail Criteria:** Assertion
* **Test Type:** Constrained Random
* **Coverage Method:** Assertion Coverage
* **Applicable Cores:** CV32A6_v0.1.0, CV32A6-step2, CV64A6-step3
* **Unique verification tag:** VP_CVXIF_F002_S007_I000
* **Link to Coverage:** 
* **Comments**
  
  *(none)*  
  
## Feature: Custom Instructions

### Sub-feature: 000_CUS_ADD

#### Item: 000

* **Requirement location:** ../../../../docs/01_cva6_user/CVX_Interface_Coprocessor.rst
* **Feature Description**
  
  cus_add rd, rs1, rs2 (custom-3, funct3 = 1, funct7 = 0)  
  rd = rs1 + rs2  
  cus_add works in all privilege modes
* **Verification Goals**
  
  Register operands:  
    
  All possible rs1 registers are used.  
  All possible rs2 registers are used.  
  All possible rd registers are used.  
  All possible register combinations where rs1 == rd are used  
  All possible register combinations where rs2 == rd are used
* **Pass/Fail Criteria:** Check RM
* **Test Type:** Constrained Random
* **Coverage Method:** Functional Coverage
* **Applicable Cores:** CV32A6_v0.1.0, CV32A6-step2, CV64A6-step3
* **Unique verification tag:** VP_CVXIF_F003_S000_I000
* **Link to Coverage:** uvme_cva6_pkg.cvxif_operands_cg
* **Comments**
  
  *(none)*  
  
#### Item: 001

* **Requirement location:** ../../../../docs/01_cva6_user/CVX_Interface_Coprocessor.rst
* **Feature Description**
  
  cus_add rd, rs1, rs2 (custom-3, funct3 = 1, funct7 = 0)  
  rd = rs1 + rs2  
  cus_add works in all privilege modes
* **Verification Goals**
  
  Input operands:  
    
  rs1 value is +ve, -ve and zero  
  rs2 value is +ve, -ve and zero  
  All combinations of rs1 and rs2 +ve, -ve, and zero values are used  
  All bits of rs1 are toggled  
  All bits of rs2 are toggled
* **Pass/Fail Criteria:** NDY (Not Defined Yet)
* **Test Type:** NDY (Not Defined Yet)
* **Coverage Method:** NDY (Not Defined Yet)
* **Applicable Cores:** CV32A6_v0.1.0, CV32A6-step2, CV64A6-step3
* **Unique verification tag:** VP_CVXIF_F003_S000_I001
* **Link to Coverage:** 
* **Comments**
  
  *(none)*  
  
#### Item: 002

* **Requirement location:** ../../../../docs/01_cva6_user/CVX_Interface_Coprocessor.rst
* **Feature Description**
  
  cus_add rd, rs1, rs2 (custom-3, funct3 = 1, funct7 = 0)  
  rd = rs1 + rs2  
  cus_add works in all privilege modes
* **Verification Goals**
  
  Output result:  
    
  rd value is +ve, -ve and zero  
  All bits of rd are toggled
* **Pass/Fail Criteria:** NDY (Not Defined Yet)
* **Test Type:** NDY (Not Defined Yet)
* **Coverage Method:** NDY (Not Defined Yet)
* **Applicable Cores:** CV32A6_v0.1.0, CV32A6-step2, CV64A6-step3
* **Unique verification tag:** VP_CVXIF_F003_S000_I002
* **Link to Coverage:** 
* **Comments**
  
  *(none)*  
  
### Sub-feature: 001_CUS_NOP

#### Item: 000

* **Requirement location:** ../../../../docs/01_cva6_user/CVX_Interface_Coprocessor.rst
* **Feature Description**
  
  cus_nop (custom-3, funct3 = 0, funct7 = 0, other fields ignored)  
  No operation, no write-back
* **Verification Goals**
  
  Instruction executed
* **Pass/Fail Criteria:** Check RM
* **Test Type:** Constrained Random
* **Coverage Method:** Functional Coverage
* **Applicable Cores:** CV32A6_v0.1.0, CV32A6-step2, CV64A6-step3
* **Unique verification tag:** VP_CVXIF_F003_S001_I000
* **Link to Coverage:** uvme_cva6_pkg.cvxif_instr_cg
* **Comments**
  
  *(none)*  
  
### Sub-feature: 003_CUS_S_ADD

#### Item: 000

* **Requirement location:** ../../../../docs/01_cva6_user/CVX_Interface_Coprocessor.rst
* **Feature Description**
  
  REMOVED from the example coprocessor.  
  cus_s_add rd, rs1, rs2  
  rd = rs1 + rs2  
  cus_s_add works in supervisor privilege mode
* **Verification Goals**
  
  Register operands:  
    
  if (mode == s)  
  All possible rs1 registers are used.  
  All possible rs2 registers are used.  
  All possible rd registers are used.  
  All possible register combinations where rs1 == rd are used  
  All possible register combinations where rs2 == rd are used  
    
  else if (mode != s)  
  illegal exception raised on hte CPU
* **Pass/Fail Criteria:** Check RM
* **Test Type:** Constrained Random
* **Coverage Method:** N/A
* **Applicable Cores:** CV32A6_v0.1.0, CV32A6-step2, CV64A6-step3
* **Unique verification tag:** VP_CVXIF_F003_S003_I000
* **Link to Coverage:** 
* **Comments**
  
  Instruction removed from the example coprocessor (cvxif_instr_pkg): in CV-X-IF v1.0.0 (core-v-xif docs/source/x_ext.rst, tag v1.0.0) the mode signal of the issue request only exists with the memory interface, and "As coprocessors must be unprivileged, the mode signal may only be used in memory transactions". Kept for the history of the plan, not verified.
#### Item: 001

* **Requirement location:** ../../../../docs/01_cva6_user/CVX_Interface_Coprocessor.rst
* **Feature Description**
  
  REMOVED from the example coprocessor.  
  cus_s_add rd, rs1, rs2  
  rd = rs1 + rs2  
  cus_s_add works in supervisor privilege mode
* **Verification Goals**
  
  Input operands:  
    
  if (mode == s)  
  rs1 value is +ve, -ve and zero  
  rs2 value is +ve, -ve and zero  
  All combinations of rs1 and rs2 +ve, -ve, and zero values are used  
  All bits of rs1 are toggled  
  All bits of rs2 are toggled  
    
  else if (mode != s)  
  illegal exception raised on the CPU
* **Pass/Fail Criteria:** NDY (Not Defined Yet)
* **Test Type:** NDY (Not Defined Yet)
* **Coverage Method:** NDY (Not Defined Yet)
* **Applicable Cores:** CV32A6_v0.1.0, CV32A6-step2, CV64A6-step3
* **Unique verification tag:** VP_CVXIF_F003_S003_I001
* **Link to Coverage:** 
* **Comments**
  
  Instruction removed from the example coprocessor (cvxif_instr_pkg): in CV-X-IF v1.0.0 (core-v-xif docs/source/x_ext.rst, tag v1.0.0) the mode signal of the issue request only exists with the memory interface, and "As coprocessors must be unprivileged, the mode signal may only be used in memory transactions". Kept for the history of the plan, not verified.
#### Item: 002

* **Requirement location:** ../../../../docs/01_cva6_user/CVX_Interface_Coprocessor.rst
* **Feature Description**
  
  REMOVED from the example coprocessor.  
  cus_s_add rd, rs1, rs2  
  rd = rs1 + rs2  
  cus_s_add works in supervisor privilege mode
* **Verification Goals**
  
  Output operands:  
    
  if (mode == s)  
  rd value is +ve, -ve and zero  
  All bits of rd are toggled  
    
  else if (mode != s)  
  illegal exception raised on the CPU
* **Pass/Fail Criteria:** NDY (Not Defined Yet)
* **Test Type:** NDY (Not Defined Yet)
* **Coverage Method:** NDY (Not Defined Yet)
* **Applicable Cores:** CV32A6_v0.1.0, CV32A6-step2, CV64A6-step3
* **Unique verification tag:** VP_CVXIF_F003_S003_I002
* **Link to Coverage:** 
* **Comments**
  
  Instruction removed from the example coprocessor (cvxif_instr_pkg): in CV-X-IF v1.0.0 (core-v-xif docs/source/x_ext.rst, tag v1.0.0) the mode signal of the issue request only exists with the memory interface, and "As coprocessors must be unprivileged, the mode signal may only be used in memory transactions". Kept for the history of the plan, not verified.
### Sub-feature: 004_CUS_U_ADD

#### Item: 000

* **Requirement location:** ../../../../docs/01_cva6_user/CVX_Interface_Coprocessor.rst
* **Feature Description**
  
  REMOVED from the example coprocessor.  
  cus_u_add rd, rs1, rs2  
  rd = rs1 + rs2  
  cus_u_add works in User privilege mode
* **Verification Goals**
  
  Register operands:  
    
  if (mode == u)  
  All possible rs1 registers are used.  
  All possible rs2 registers are used.  
  All possible rd registers are used.  
  All possible register combinations where rs1 == rd are used  
  All possible register combinations where rs2 == rd are used  
    
  else if (mode != u)  
  illegal exception raised on hte CPU
* **Pass/Fail Criteria:** Check RM
* **Test Type:** Constrained Random
* **Coverage Method:** N/A
* **Applicable Cores:** CV32A6_v0.1.0, CV32A6-step2, CV64A6-step3
* **Unique verification tag:** VP_CVXIF_F003_S004_I000
* **Link to Coverage:** 
* **Comments**
  
  Instruction removed from the example coprocessor (cvxif_instr_pkg): in CV-X-IF v1.0.0 (core-v-xif docs/source/x_ext.rst, tag v1.0.0) the mode signal of the issue request only exists with the memory interface, and "As coprocessors must be unprivileged, the mode signal may only be used in memory transactions". Kept for the history of the plan, not verified.
#### Item: 001

* **Requirement location:** ../../../../docs/01_cva6_user/CVX_Interface_Coprocessor.rst
* **Feature Description**
  
  REMOVED from the example coprocessor.  
  cus_u_add rd, rs1, rs2  
  rd = rs1 + rs2  
  cus_u_add works in User privilege mode
* **Verification Goals**
  
  Input operands:  
    
  if (mode == u)  
  rs1 value is +ve, -ve and zero  
  rs2 value is +ve, -ve and zero  
  All combinations of rs1 and rs2 +ve, -ve, and zero values are used  
  All bits of rs1 are toggled  
  All bits of rs2 are toggled  
    
  else if (mode != u)  
  illegal exception raised on the CPU
* **Pass/Fail Criteria:** NDY (Not Defined Yet)
* **Test Type:** NDY (Not Defined Yet)
* **Coverage Method:** NDY (Not Defined Yet)
* **Applicable Cores:** CV32A6_v0.1.0, CV32A6-step2, CV64A6-step3
* **Unique verification tag:** VP_CVXIF_F003_S004_I001
* **Link to Coverage:** 
* **Comments**
  
  Instruction removed from the example coprocessor (cvxif_instr_pkg): in CV-X-IF v1.0.0 (core-v-xif docs/source/x_ext.rst, tag v1.0.0) the mode signal of the issue request only exists with the memory interface, and "As coprocessors must be unprivileged, the mode signal may only be used in memory transactions". Kept for the history of the plan, not verified.
#### Item: 002

* **Requirement location:** ../../../../docs/01_cva6_user/CVX_Interface_Coprocessor.rst
* **Feature Description**
  
  REMOVED from the example coprocessor.  
  cus_u_add rd, rs1, rs2  
  rd = rs1 + rs2  
  cus_u_add works in User privilege mode
* **Verification Goals**
  
  Output operands:  
    
  if (mode == u)  
  rd value is +ve, -ve and zero  
  All bits of rd are toggled  
    
  else if (mode != u)  
  illegal exception raised on the CPU
* **Pass/Fail Criteria:** NDY (Not Defined Yet)
* **Test Type:** NDY (Not Defined Yet)
* **Coverage Method:** NDY (Not Defined Yet)
* **Applicable Cores:** CV32A6_v0.1.0, CV32A6-step2, CV64A6-step3
* **Unique verification tag:** VP_CVXIF_F003_S004_I002
* **Link to Coverage:** 
* **Comments**
  
  Instruction removed from the example coprocessor (cvxif_instr_pkg): in CV-X-IF v1.0.0 (core-v-xif docs/source/x_ext.rst, tag v1.0.0) the mode signal of the issue request only exists with the memory interface, and "As coprocessors must be unprivileged, the mode signal may only be used in memory transactions". Kept for the history of the plan, not verified.
### Sub-feature: 005_CUS_ADD_MULTI

#### Item: 000

* **Requirement location:** ../../../../docs/01_cva6_user/CVX_Interface_Coprocessor.rst
* **Feature Description**
  
  cus_add_multi rd, rs1, rs2 (custom-3, funct3 = 1, funct7 = 3)  
  rd = rs1 + rs2  
  cus_add_multi works in all privilege modes
* **Verification Goals**
  
  Register operands:  
    
  All possible rs1 registers are used.  
  All possible rs2 registers are used.  
  All possible rd registers are used.  
  All possible register combinations where rs1 == rd are used  
  All possible register combinations where rs2 == rd are used
* **Pass/Fail Criteria:** Check RM
* **Test Type:** Constrained Random
* **Coverage Method:** Functional Coverage
* **Applicable Cores:** CV32A6_v0.1.0, CV32A6-step2, CV64A6-step3
* **Unique verification tag:** VP_CVXIF_F003_S005_I000
* **Link to Coverage:** uvme_cva6_pkg.cvxif_operands_cg
* **Comments**
  
  *(none)*  
  
#### Item: 001

* **Requirement location:** ../../../../docs/01_cva6_user/CVX_Interface_Coprocessor.rst
* **Feature Description**
  
  cus_add_multi rd, rs1, rs2 (custom-3, funct3 = 1, funct7 = 3)  
  rd = rs1 + rs2  
  cus_add_multi works in all privilege modes
* **Verification Goals**
  
  Input operands:  
    
  rs1 value is +ve, -ve and zero  
  rs2 value is +ve, -ve and zero  
  All combinations of rs1 and rs2 +ve, -ve, and zero values are used  
  All bits of rs1 are toggled  
  All bits of rs2 are toggled
* **Pass/Fail Criteria:** NDY (Not Defined Yet)
* **Test Type:** NDY (Not Defined Yet)
* **Coverage Method:** NDY (Not Defined Yet)
* **Applicable Cores:** CV32A6_v0.1.0, CV32A6-step2, CV64A6-step3
* **Unique verification tag:** VP_CVXIF_F003_S005_I001
* **Link to Coverage:** 
* **Comments**
  
  *(none)*  
  
#### Item: 002

* **Requirement location:** ../../../../docs/01_cva6_user/CVX_Interface_Coprocessor.rst
* **Feature Description**
  
  cus_add_multi rd, rs1, rs2 (custom-3, funct3 = 1, funct7 = 3)  
  rd = rs1 + rs2  
  cus_add_multi works in all privilege modes
* **Verification Goals**
  
  Output result:  
    
  rd value is +ve, -ve and zero  
  All bits of rd are toggled
* **Pass/Fail Criteria:** NDY (Not Defined Yet)
* **Test Type:** NDY (Not Defined Yet)
* **Coverage Method:** NDY (Not Defined Yet)
* **Applicable Cores:** CV32A6_v0.1.0, CV32A6-step2, CV64A6-step3
* **Unique verification tag:** VP_CVXIF_F003_S005_I002
* **Link to Coverage:** 
* **Comments**
  
  *(none)*  
  
#### Item: 003

* **Requirement location:** ../../../../docs/01_cva6_user/CVX_Interface_Coprocessor.rst
* **Feature Description**
  
  cus_add_multi rd, rs1, rs2 (custom-3, funct3 = 1, funct7 = 3)  
  rd = rs1 + rs2  
  cus_add_multi works in all privilege modes
* **Verification Goals**
  
  Check all delays from min to max
* **Pass/Fail Criteria:** Check RM
* **Test Type:** Constrained Random
* **Coverage Method:** Functional Coverage
* **Applicable Cores:** CV32A6_v0.1.0, CV32A6-step2, CV64A6-step3
* **Unique verification tag:** VP_CVXIF_F003_S005_I003
* **Link to Coverage:** 
* **Comments**
  
  The example coprocessor executes cus_add_multi in one cycle: the multi-cycle and out-of-order results are covered by cus_mul_long and cus_wait (010_CUS_LONG).
### Sub-feature: 006_CUS_EXC

#### Item: 000

* **Requirement location:** ../../../../docs/01_cva6_user/CVX_Interface_Coprocessor.rst
* **Feature Description**
  
  REMOVED from the example coprocessor.  
  cus_exc imm[5:0]  
  mcause[5:0] = imm[5:0]  
  cus_exc raise an exception on the CPU base on the imm value
* **Verification Goals**
  
  Check all possible imm value
* **Pass/Fail Criteria:** NDY (Not Defined Yet)
* **Test Type:** NDY (Not Defined Yet)
* **Coverage Method:** NDY (Not Defined Yet)
* **Applicable Cores:** CV32A6_v0.1.0, CV32A6-step2, CV64A6-step3
* **Unique verification tag:** VP_CVXIF_F003_S006_I000
* **Link to Coverage:** 
* **Comments**
  
  Instruction removed from the example coprocessor (cvxif_instr_pkg): a CV-X-IF v1.0.0 result carries no exception without the memory interface. Kept for the history of the plan, not verified.
### Sub-feature: 007_CUS_ADD_RS3

#### Item: 000

* **Requirement location:** ../../../../docs/01_cva6_user/CVX_Interface_Coprocessor.rst
* **Feature Description**
  
  cus_add_rs3_madd/msub/nmsub/nmadd rd, rs1, rs2, rs3 (R4-type, MADD/MSUB/NMSUB/NMADD opcodes, funct3 = 0, funct2 = 0)  
  rd = rs1 + rs2 + rs3, rs1 - rs2 - rs3, ~(rs1 - rs2 - rs3), ~(rs1 + rs2 + rs3)  
  cus_add_rs3_rtype rs1, rs2, rs3 (custom-3, funct3 = 1, funct7 = 4, rs3 in the rd field)  
  rs3 = rs1 + rs2 + rs3  
  Work in all privilege modes  
    
  X_NUM_RS == 3 (with X_NUM_RS == 2, rs3 is taken as 0)  
  The R4-type opcodes are only offloaded when the core does not execute them (no F extension or mstatus.FS = Off)
* **Verification Goals**
  
  Register operands:  
    
  if (X_NUM_RS == 3)  
  All possible rs1 registers are used.  
  All possible rs2 registers are used.  
  All possible rs3 registers are used.  
  All possible rd registers are used.  
  All possible register combinations where rs1 == rd are used  
  All possible register combinations where rs2 == rd are used  
  All possible register combinations where rs3 == rd are used  
    
    
  else if (X_NUM_RS != 3)  
  rs3 taken as 0
* **Pass/Fail Criteria:** Check RM
* **Test Type:** Constrained Random
* **Coverage Method:** Functional Coverage
* **Applicable Cores:** CV32A6_v0.1.0, CV32A6-step2, CV64A6-step3
* **Unique verification tag:** VP_CVXIF_F003_S007_I000
* **Link to Coverage:** uvme_cva6_pkg.cvxif_operands_cg
* **Comments**
  
  *(none)*  
  
#### Item: 001

* **Requirement location:** ../../../../docs/01_cva6_user/CVX_Interface_Coprocessor.rst
* **Feature Description**
  
  cus_add_rs3_madd/msub/nmsub/nmadd rd, rs1, rs2, rs3 (R4-type, MADD/MSUB/NMSUB/NMADD opcodes, funct3 = 0, funct2 = 0)  
  rd = rs1 + rs2 + rs3, rs1 - rs2 - rs3, ~(rs1 - rs2 - rs3), ~(rs1 + rs2 + rs3)  
  cus_add_rs3_rtype rs1, rs2, rs3 (custom-3, funct3 = 1, funct7 = 4, rs3 in the rd field)  
  rs3 = rs1 + rs2 + rs3  
  Work in all privilege modes  
    
  X_NUM_RS == 3 (with X_NUM_RS == 2, rs3 is taken as 0)  
  The R4-type opcodes are only offloaded when the core does not execute them (no F extension or mstatus.FS = Off)
* **Verification Goals**
  
  Input operands:  
    
  if (X_NUM_RS == 3)  
  rs1 value is +ve, -ve and zero  
  rs2 value is +ve, -ve and zero  
  rs3 value is +ve, -ve and zero  
  All combinations of rs1, rs2 and rs3 +ve, -ve, and zero values are used  
  All bits of rs1 are toggled  
  All bits of rs2 are toggled  
  All bits of rs3 are toggled  
    
  else if (X_NUM_RS != 3)  
  rs3 taken as 0
* **Pass/Fail Criteria:** NDY (Not Defined Yet)
* **Test Type:** NDY (Not Defined Yet)
* **Coverage Method:** NDY (Not Defined Yet)
* **Applicable Cores:** CV32E40P, CV32E40S, CV32E40X, CV32A6_v0.1.0, CV32A6-step2, CV64A6-step3
* **Unique verification tag:** VP_CVXIF_F003_S007_I001
* **Link to Coverage:** 
* **Comments**
  
  *(none)*  
  
#### Item: 002

* **Requirement location:** ../../../../docs/01_cva6_user/CVX_Interface_Coprocessor.rst
* **Feature Description**
  
  cus_add_rs3_madd/msub/nmsub/nmadd rd, rs1, rs2, rs3 (R4-type, MADD/MSUB/NMSUB/NMADD opcodes, funct3 = 0, funct2 = 0)  
  rd = rs1 + rs2 + rs3, rs1 - rs2 - rs3, ~(rs1 - rs2 - rs3), ~(rs1 + rs2 + rs3)  
  cus_add_rs3_rtype rs1, rs2, rs3 (custom-3, funct3 = 1, funct7 = 4, rs3 in the rd field)  
  rs3 = rs1 + rs2 + rs3  
  Work in all privilege modes  
    
  X_NUM_RS == 3 (with X_NUM_RS == 2, rs3 is taken as 0)  
  The R4-type opcodes are only offloaded when the core does not execute them (no F extension or mstatus.FS = Off)
* **Verification Goals**
  
  Output operands:  
    
  if (X_NUM_RS == 3)  
  rd value is +ve, -ve and zero  
  All bits of rd are toggled  
    
  else if (X_NUM_RS != 3)  
  rs3 taken as 0
* **Pass/Fail Criteria:** NDY (Not Defined Yet)
* **Test Type:** NDY (Not Defined Yet)
* **Coverage Method:** NDY (Not Defined Yet)
* **Applicable Cores:** CV32A6_v0.1.0, CV32A6-step2, CV64A6-step3
* **Unique verification tag:** VP_CVXIF_F003_S007_I002
* **Link to Coverage:** 
* **Comments**
  
  *(none)*  
  
### Sub-feature: 008_CUS_DOUBLE

#### Item: 000

* **Requirement location:** ../../../../docs/01_cva6_user/CVX_Interface_Coprocessor.rst
* **Feature Description**
  
  cus_double_rs1 rd, rs1, rs2 (custom-3, funct3 = 1, funct7 = 1)  
  rd = rs1 + rs1, rs2 not read  
  cus_double_rs2 rd, rs1, rs2 (custom-3, funct3 = 1, funct7 = 2)  
  rd = rs2 + rs2, rs1 not read
* **Verification Goals**
  
  Register operands:  
    
  All possible rd and read source registers are used.  
  The source register that is not read has a pending write (read-after-write hazard) and does not stall the issue (register_read / rs_valid)
* **Pass/Fail Criteria:** Check RM
* **Test Type:** Constrained Random
* **Coverage Method:** Functional Coverage
* **Applicable Cores:** CV32A6_v0.1.0, CV32A6-step2, CV64A6-step3
* **Unique verification tag:** VP_CVXIF_F003_S008_I000
* **Link to Coverage:** uvme_cva6_pkg.cvxif_operands_cg
* **Comments**
  
  Directed test cvxif_raw_unread
### Sub-feature: 009_CUS_ACC

#### Item: 000

* **Requirement location:** ../../../../docs/01_cva6_user/CVX_Interface_Coprocessor.rst
* **Feature Description**
  
  cus_acc_set rs1 (custom-3, funct3 = 2, funct7 = 0): acc = rs1, no write-back  
  cus_acc_add rd, rs1 (funct7 = 1): acc = acc + rs1, rd = acc  
  cus_acc_get rd (funct7 = 2): rd = acc  
  acc is the architectural state of the coprocessor, reset to 0
* **Verification Goals**
  
  Stateful execution:  
    
  The accumulator is only changed by committed instructions, in program order  
  A killed (wrong path, flushed) cus_acc_* leaves acc unchanged  
  A cus_acc_* squashed by the flush of an older fence and replayed is applied once  
  Back-to-back stateful instructions, and stateful after stateless and long-latency instructions
* **Pass/Fail Criteria:** Self-Check
* **Test Type:** Directed SelfChk
* **Coverage Method:** Functional Coverage
* **Applicable Cores:** CV32A6_v0.1.0, CV32A6-step2, CV64A6-step3
* **Unique verification tag:** VP_CVXIF_F003_S009_I000
* **Link to Coverage:** uvme_cva6_pkg.cvxif_instr_cg
* **Comments**
  
  Directed tests cvxif_stateful_long, cvxif_spec_kill, cvxif_spec_branch
### Sub-feature: 010_CUS_LONG

#### Item: 000

* **Requirement location:** ../../../../docs/01_cva6_user/CVX_Interface_Coprocessor.rst
* **Feature Description**
  
  cus_mul_long rd, rs1, rs2 (custom-3, funct3 = 2, funct7 = 3): rd = rs1 * rs2 (low XLEN bits), LongLatency (16) cycles, pipelined  
  cus_wait rd, rs1, rs2 (funct7 = 5): rd = rs1 after rs2[5:0] + 1 cycles
* **Verification Goals**
  
  Long latency and out-of-order results:  
    
  Several long-latency instructions in flight  
  Results returned out of program order (cus_wait with decreasing latencies)  
  Kill of an in-flight long-latency instruction
* **Pass/Fail Criteria:** Self-Check
* **Test Type:** Directed SelfChk
* **Coverage Method:** Functional Coverage
* **Applicable Cores:** CV32A6_v0.1.0, CV32A6-step2, CV64A6-step3
* **Unique verification tag:** VP_CVXIF_F003_S010_I000
* **Link to Coverage:** uvme_cva6_pkg.cvxif_instr_cg
* **Comments**
  
  Directed tests cvxif_stateful_long, cvxif_loop_throughput
### Sub-feature: 011_CUS_MACC_LONG

#### Item: 000

* **Requirement location:** ../../../../docs/01_cva6_user/CVX_Interface_Coprocessor.rst
* **Feature Description**
  
  cus_macc_long rd, rs1, rs2 (custom-3, funct3 = 2, funct7 = 4)  
  acc = acc + rs1 * rs2, rd = acc, LongLatency cycles  
  Stateful and long latency: starts once committed
* **Verification Goals**
  
  Chained cus_macc_long in flight  
  cus_macc_long mixed with cus_acc_* in program order  
  A killed cus_macc_long leaves acc unchanged
* **Pass/Fail Criteria:** Self-Check
* **Test Type:** Directed SelfChk
* **Coverage Method:** Functional Coverage
* **Applicable Cores:** CV32A6_v0.1.0, CV32A6-step2, CV64A6-step3
* **Unique verification tag:** VP_CVXIF_F003_S011_I000
* **Link to Coverage:** uvme_cva6_pkg.cvxif_instr_cg
* **Comments**
  
  Directed tests cvxif_stateful_long, cvxif_loop_throughput
### Sub-feature: 012_CUS_COMPRESSED

#### Item: 000

* **Requirement location:** ../../../../docs/01_cva6_user/CVX_Interface_Coprocessor.rst
* **Feature Description**
  
  cus_cnop (quadrant 0, funct3 = 0b111, bit 12 = 0): expanded to cus_nop  
  cus_cadd rs1, rs2 (quadrant 0, funct3 = 0b111, bit 12 = 1): expanded to cus_add rs1, rs1, rs2  
  Offloaded through the compressed interface
* **Verification Goals**
  
  Both instructions offloaded and expanded  
  All possible rs1 and rs2 registers of cus_cadd are used
* **Pass/Fail Criteria:** Check RM
* **Test Type:** Constrained Random
* **Coverage Method:** Functional Coverage
* **Applicable Cores:** CV32A6_v0.1.0, CV32A6-step2, CV64A6-step3
* **Unique verification tag:** VP_CVXIF_F003_S012_I000
* **Link to Coverage:** uvme_cva6_pkg.cvxif_instr_cg
* **Comments**
  
  Only offloaded on targets where the core does not decode the encoding itself (c.fsw / c.sd)
