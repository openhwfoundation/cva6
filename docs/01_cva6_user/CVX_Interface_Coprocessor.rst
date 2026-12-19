..
   Copyright (c) 2023 OpenHW Group
   Copyright (c) 2023 Thales

   SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1

.. Level 1
   =======

   Level 2
   -------

   Level 3
   ~~~~~~~

   Level 4
   ^^^^^^^

.. _cva6_cvx_interface_coprocessor:

CV-X-IF Interface and Coprocessor
=================================

The CV-X-IF interface of CVA6 allows to extend its supported instruction set
with external coprocessors.

*Applicability of this chapter to configurations:*

.. csv-table::
   :widths: auto
   :align: left
   :header: "Configuration", "Implementation"

   "CV32A60AX", "CV-X-IF included"
   "CV32A60X", "CV-X-IF included"
   "CV64A6_MMU", "CV-X-IF included"


CV-X-IF interface specification
-------------------------------

Description
~~~~~~~~~~~
This design specification presents global functionalities of
Core-V-eXtension-Interface (XIF, CVXIF, CV-X-IF, X-interface) in the CVA6 core.

.. code-block:: text

   The CORE-V X-Interface is a RISC-V eXtension interface that provides a
   generalized framework suitable to implement custom coprocessors and ISA
   extensions for existing RISC-V processors.

   --core-v-xif Readme, https://github.com/openhwgroup/core-v-xif

The specification of the CV-X-IF bus protocol can be found at [CV-X-IF].

CV-X-IF aims to:

* Create interfaces to connect a coprocessor to the CVA6 to execute instructions.
* Offload CVA6 illegal instructions to the coprocessor to be executed.
* Get the results of offloaded instructions from the coprocessor so they are written back into the CVA6 register file.
* Add standard RISC-V instructions unsupported by CVA6 or custom instructions and implement them in a coprocessor.
* Kill offloaded instructions to allow speculative execution in the coprocessor.
* Connect the coprocessor to memory via the CVA6 Load and Store Unit. (Unsupported in CVA6 yet)

The coprocessor operates like another functional unit so it is connected to
the CVA6 in the execute stage.

The 3 mandatory interfaces from the CV-X-IF specification (issue, commit and result)
have been implemented. The compressed interface is implemented too. It is driven
from the decode stage (``cvxif_compressed_if_driver``).
Memory Interface and Memory result interface are not yet implemented in the CVA6.

Supported Parameters
~~~~~~~~~~~~~~~~~~~~
The following table presents CVXIF parameters supported by CVA6.

=============== =========================== ===============================================
Signal          Value                       Description
=============== =========================== ===============================================
**X_NUM_RS**    int: 2 or 3 (configurable)  | Number of register file read ports that can
                                            | be used by the eXtension interface
**X_ID_WIDTH**  int: 3                      | Identification width for the eXtension
                                            | interface
**X_MEM_WIDTH** n/a (feature not supported) | Memory access width for loads/stores via the
                                            | eXtension interface
**X_RFR_WIDTH** int: ``XLEN`` (32 or 64)    | Register file read access width for the
                                            | eXtension interface
**X_RFW_WIDTH** int: ``XLEN`` (32 or 64)    | Register file write access width for the
                                            | eXtension interface
**X_MISA**      logic[31:0]: 0x0000_0000    | MISA extensions implemented on the eXtension
                                            | interface
=============== =========================== ===============================================

CV-X-IF Enabling
~~~~~~~~~~~~~~~~
CV-X-IF can be enabled or disabled via the ``CVA6ConfigCvxifEn`` parameter in the SystemVerilog source code.

Illegal instruction decoding
~~~~~~~~~~~~~~~~~~~~~~~~~~~~
The CVA6 decoder module detects illegal instructions for the CVA6, prepares exception field
with relevant information (exception code "ILLEGAL INSTRUCTION", instruction value).

The exception valid flag is raised in CVA6 decoder when CV-X-IF is disabled. Otherwise
it is not raised at this stage because the decision belongs to the coprocessor
after the offload process.

RS3 support
~~~~~~~~~~~
The number of source registers used by the CV-X-IF coprocessor is configurable with 2 or
3 source registers.

If CV-X-IF is enabled and configured with 3 source registers,
a third read port is added to the CVA6 general purpose register file.

Description of interface connections between CVA6 and Coprocessor
~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~
The issue and register interfaces are driven from the issue stage
(``cvxif_issue_register_if_driver``). The commit interface is driven from the
commit control of the issue stage (``cvxif_commit_ctrl``). The result interface
is driven from the CV-X-IF functional unit of the execute stage (``cvxif_fu``).
Here is *how* and *to what* CV-X-IF interfaces are connected to the CVA6.

* Issue interface
   - Request
      + | An instruction is only offloaded on the first issue port, one at a time.
      + | Scoreboard transaction id is connected to ``issue_req.id`` signal.
        | Therefore scoreboard ids and offloaded instruction ids are linked
        | together (equal in this implementation). It allows the CVA6 to do out
        | of order execution with the coprocessor in the same way as other
        | functional units.
      + | Undecoded instruction is connected to ``issue_req.instr``.
      + | ``issue_valid`` is set for a valid instruction of the CVXIF functional
        | unit without decode exception. It is cleared during a flush. It stays
        | set until the coprocessor completes the transaction (``issue_ready``).
        | Until then, the instruction is not acknowledged to the scoreboard.
   - Response
      + | The transaction completes when ``issue_valid`` and ``issue_ready`` are
        | both set. The instruction is then allocated in the scoreboard in the
        | same cycle, whether it is accepted or rejected. This holds even if a
        | source register it does not read is still being waited for. So the
        | coprocessor never sees the same id offered twice while it is in flight.
      + | If ``issue_resp.accept`` is set, the coprocessor accepts the offloaded
        | instruction. The instruction gets one commit transaction. If it is not
        | killed, it also gets one result transaction.
      + | If ``issue_resp.accept`` is not set, the offloaded instruction is
        | illegal. It is allocated in the scoreboard with no functional unit and
        | an illegal instruction exception. It completes the next cycle and traps
        | at commit. It never uses the writeback port of the coprocessor results.

* Register interface
   - | Issue and register transactions are synchronous
     | (``X_ISSUE_REGISTER_SPLIT = 0``). ``register_valid`` is ``issue_valid``.
     | ``register.id`` and ``register.hartid`` are those of the issue request.
   - | Operands are connected to ``register.rs``: ``rs1``, ``rs2``, and ``rs3``
     | with 3 source registers. They are forwarded like the operands of the
     | other functional units.
   - | ``register.rs_valid[i]`` is set when operand ``i`` has no pending
     | read-after-write hazard. If an older instruction still produces an
     | operand, the operand is given later while the transaction is held. The
     | coprocessor only accepts the instruction once the registers it reads are
     | valid. It ignores the validity of the registers it does not read.

* Commit interface
   - | An offloaded instruction is speculative while an older instruction can
     | still kill it, by a trap or a flush at retirement. Every instruction
     | that completed its issue transaction, accepted or rejected, is covered
     | by exactly one commit transaction. One transaction may cover several
     | instructions. At most one transaction is sent per cycle, by priority:
   - | Flush of the scoreboard: ``commit_kill = 1`` is sent for the oldest
     | pending instruction, accepted or not. This kills it and all younger ones.
   - | Head of the scoreboard: no older instruction can kill it any more.
     | ``commit_kill = 1`` is only sent for an accepted head with an exception.
     | Otherwise ``commit_kill = 0`` is sent, also for a rejected head. The
     | coprocessor does not hold a rejected head, and ``commit_kill = 1``
     | would also kill the younger offloaded instructions. The commit of an
     | accepted head is held while a trigger (Sdtrig) is about to raise its
     | exception on it. The flush of that exception kills it.
   - | Safe point of the scoreboard. The safe prefix is the set of entries from
     | the head up to the first one whose retirement could still trap or flush
     | the pipeline. Every entry of the prefix will retire. An accepted
     | instruction is safe from its allocation, because without the memory
     | interface a coprocessor result has no exception. So one commit with
     | ``commit_kill = 0`` names the youngest pending accepted instruction of
     | the prefix. It covers this instruction and every older one. The commit is
     | thus sent before the instruction reaches the head, for example behind a
     | division. A rejected instruction has an exception, so it is never in the
     | prefix. The safe point is off in debug mode, during single step and
     | while an icount, etrigger or itrigger trigger is armed. The commit is
     | then sent at the head.
   - | Commit ids are ``commit.id`` = scoreboard id, ``commit.hartid`` = hart id.
     | An instruction committed with ``commit_kill = 0`` always retires.
     | A commit delayed by a higher priority transaction is sent in a later
     | cycle.

* Result interface
   - Request
      + | Ready signal of result interface is always set as CVA6 is always ready
        | to take a result from coprocessor for an accepted offloaded instruction.
   - Response
      + | Result response is directly connected to writeback bus of the CV-X-IF
        | functional unit.
      + | Valid signal of result interface is connected to valid signal of
        | writeback bus.
      + | Id signal of result interface is connected to scoreboard id of
        | writeback bus.
      + | Write enable signal of result interface is connected to a dedicated CV-X-IF WE
        | signal in CVA6 which signals scoreboard if a writeback should happen
        | or not to the CVA6 register file.
      + | A coprocessor result carries no exception.
      + | A result only arrives after the commit transaction of its instruction.
        | The scoreboard head waits for it as for any other functional unit. The
        | commit of an accepted instruction is sent at the latest when it reaches
        | the head. So there is no deadlock.

Coprocessor recommendations for use with CVA6's CV-X-IF
-------------------------------------------------------

CVA6 supports all coprocessors supporting the CV-X-IF specification with the exception of :

* Coprocessor requiring the Memory interface and Memory result interface (not implemented in CVA6 yet).
   - All memory transaction should happen via the Issue interface, i.e. Load into CVA6 register file
     then initialize an issue transaction.

On the compressed interface, CVA6 only offers to the coprocessor a 16-bit instruction
that it decodes as illegal. CVA6 implements the RISC-V Compressed extension (RVC),
which leaves little encoding space for custom compressed instructions.

Stateful coprocessors are supported. The coprocessor chooses, per instruction,
what it may execute speculatively.

* A stateless instruction only writes its destination register. It may be
  executed as soon as it is accepted. Its result is only returned after its
  commit transaction with ``commit_kill = 0``. The result is dropped if the
  instruction is killed.
* A stateful instruction changes a state of the coprocessor. It must not change
  that state before its commit transaction with ``commit_kill = 0``. At that
  point it is sure to retire. A killed one never runs, so no undo is needed.
* The coprocessor must accept any ``commit.id``, even one it does not hold, such
  as a rejected instruction. CVA6 commits in program order. So ``commit_kill = 0``
  on an unknown id changes nothing. ``commit_kill = 1`` on an unknown id (a
  flush) kills every uncommitted instruction.
* The coprocessor can hold ``issue_ready`` low when it cannot take a new
  instruction, for example when its instruction table is full. It can also hold
  it low while it waits for an operand (``register.rs_valid``).

The example coprocessor (``core/cvxif_example``) implements both classes. Its
stateless single and multi-cycle operations run speculatively and can complete
out of order. Its stateful operations on an accumulator run in program order once
committed (see ``cvxif_instr_pkg::is_stateful_op``).

Instructions of the example coprocessor
~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~

The instructions are defined by the ``CoproInstr`` and ``CoproCompInstr`` tables of
``core/cvxif_example/include/cvxif_instr_pkg.sv``, their operation by ``alu()``,
``latency()`` and the stateful ``case`` of ``core/cvxif_example/copro_alu.sv``. The
assembler macros are in ``verif/tests/custom/cv_xif/cvxif_macros.h``. Only an
instruction that CVA6 itself decodes as illegal is offloaded, so the MADD-family
and compressed encodings below only reach the coprocessor on configurations where
CVA6 does not implement them (no F extension, or ``mstatus.FS`` = Off, for the
MADD family; no ``c.fsw`` / ``c.sd`` for the compressed ones).

Most instructions use the custom-3 major opcode (``0x7B``, ``0b111_1011``) in the
R-type format, selected by ``funct3`` and ``funct7``:

.. code-block:: text

   31      25 24  20 19  15 14 12 11   7 6       0
   | funct7  |  rs2 |  rs1 | f3 |  rd  | 1111011 |

================== ===== ====== ===================== ===================================
Instruction        f3    funct7 Registers read        Operation
================== ===== ====== ===================== ===================================
cus_nop            0     0      none                  none, no write-back
cus_add            1     0      rs1, rs2              rd = rs1 + rs2
cus_double_rs1     1     1      rs1                   rd = rs1 + rs1
cus_double_rs2     1     2      rs2                   rd = rs2 + rs2
cus_add_multi      1     3      rs1, rs2              rd = rs1 + rs2
cus_add_rs3_rtype  1     4      rs1, rs2, rs3 = rd    rd = rs1 + rs2 + rs3
cus_acc_set        2     0      rs1                   acc = rs1, no write-back
cus_acc_add        2     1      rs1                   acc = acc + rs1; rd = acc
cus_acc_get        2     2      none                  rd = acc
cus_mul_long       2     3      rs1, rs2              rd = rs1 * rs2 (low XLEN bits)
cus_macc_long      2     4      rs1, rs2              acc = acc + rs1 * rs2; rd = acc
cus_wait           2     5      rs1, rs2              rd = rs1
================== ===== ====== ===================== ===================================

* The register fields that an instruction does not read are ignored (any value
  decodes the same instruction); ``cus_nop`` is any custom-3 word with
  ``funct3 = 0`` and ``funct7 = 0``.
* ``cus_add_rs3_rtype`` reads its third source register from the ``rd`` field and
  writes its result to the same register: ``x[rd] = x[rs1] + x[rs2] + x[rd]``.
* ``cus_add_multi`` is single-cycle in the example coprocessor: it only differs
  from ``cus_add`` by its encoding.
* ``cus_mul_long`` and ``cus_macc_long`` take ``LongLatency`` (16) cycles in a
  pipelined unit, so several can be in flight; ``cus_wait`` returns ``rs1`` after
  ``rs2[5:0] + 1`` cycles, so results come back out of order.
* ``acc`` is the architectural state of the coprocessor, reset to 0. The
  instructions that use it (``cus_acc_*``, ``cus_macc_long``) are stateful: they
  only execute once committed, in program order (the long part of
  ``cus_macc_long`` starts at its commit).
* With 2 source registers (``X_NUM_RS = 2``), the rs3 operand of
  ``cus_add_rs3_*`` is taken as 0.

The four R4-type opcodes of the fused multiply-add instructions carry the
``cus_add_rs3_*`` instructions, with ``funct3 = 0`` and ``funct2 = 0``:

.. code-block:: text

   31  27 26 25 24  20 19  15 14 12 11   7 6       0
   | rs3 | f2  |  rs2 |  rs1 | f3 |  rd  | opcode  |

================== ================== =================================
Instruction        Opcode             Operation
================== ================== =================================
cus_add_rs3_madd   MADD (``0x43``)    rd = rs1 + rs2 + rs3
cus_add_rs3_msub   MSUB (``0x47``)    rd = rs1 - rs2 - rs3
cus_add_rs3_nmsub  NMSUB (``0x4B``)   rd = ~(rs1 - rs2 - rs3)
cus_add_rs3_nmadd  NMADD (``0x4F``)   rd = ~(rs1 + rs2 + rs3)
================== ================== =================================

Two compressed instructions (quadrant 0, ``funct3 = 0b111``) are expanded through
the compressed interface:

.. code-block:: text

   15 13  12  11   7 6    2 1  0
   | 111 | b | rs1  |  rs2 | 00 |

* ``cus_cnop`` (``b = 0``): expanded to ``cus_nop``.
* ``cus_cadd`` (``b = 1``): expanded to ``cus_add rs1, rs1, rs2``, i.e.
  ``x[rs1] = x[rs1] + x[rs2]``.

Any other encoding is rejected by the coprocessor and raises an illegal
instruction exception in CVA6 (``funct3`` = 3 to 7 of custom-3, for instance).

How to use CVA6 without CV-X-IF interface
-----------------------------------------
Select a configuration with ``CVA6ConfigCvxifEn`` parameter disabled or change it for your configuration.

Never let the CV-X-IF interface unconnected with the ``CVA6ConfigCvxifEn`` parameter enabled.

How to design a coprocessor for the CV-X-IF interface
-----------------------------------------------------

We can add a custom coprocessor that implements custom instructions by modifying the example coprocessor in this repository.
This section is structured as a tutorial to implement two instructions that manipulate binary-coded decimal numbers.
That is, numbers where each 4-bit nibble represents a single base-10 digit with the value 0-9.
For example, 123 in decimal = 0x7B in hexadecimal = 0x123 in binary-coded decimal.

#. Specify your new instructions

    The example coprocessor defines its instructions on the custom-3 major opcode (``0x7B``) and on
    the MADD, MSUB, NMSUB and NMADD opcodes (see `Instructions of the example coprocessor`_); the
    custom-0 (``0x0B``) and custom-1 (``0x2B``) major opcodes are free.  Using a standard R-type
    format, each of these allows 1024 distinct instructions to be defined using the 7-bit funct7
    field and the 3-bit funct3 field.  This tutorial puts its instructions on custom-1.

    .. image:: rtype_format.png
      :width: 400
      :alt: Rtype RISC-V instruction format

    Example:

    .. code-block::

      opcode=custom1, funct7=0x00, funct3=0x00: BCDfromBin
      rf[rd] <- BCD(rf[rs1])
      Register rd is written with the binary-coded decimal equivalent of the binary integer value in rs1.
      Note: rs2 is not used.

      opcode=custom1, funct7=0x00, funct3=0x01: BCDADD
      rf[rd] <- ADD.BCD(rf[rs1], rf[rs2])
      Register rd is written with a binary-coded decimal (BCD) sum of BCD integers in registers rs1 and rs2.

    Note: The existing CVA6 example supports only register-to-register instructions with up to three
    source registers and a single destination register. New memory operations will need substantial modifications
    to the coprocessor and CVA6 system-on-chip.

#. Branch CVA6 repo

    .. code-block::

        git branch new_coprocessor
        git checkout new_coprocessor

#. Specialise the decoder function in core/cvxif_example/include/cvxif_instr_pkg.sv

    Example new lines in cvxif_instr_pkg:

    At the top, append opcodes for our new instructions to the existing 5-bit ``opcode_t`` enum,
    after its last value (``MACC_LONG = 5'b10101``). Do not remove the existing values: they are
    still used by the example coprocessor and its tests.

    .. code-block::

        typedef enum logic [4:0] {
            ILLEGAL = 5'b00000, // This one is mandatory, as we need a fall-through case that = 0.
            NOP = 5'b00001,
            ...
            MACC_LONG = 5'b10101,
            // New BCD instructions
            BCDfromBIN = 5'b10110,
            BCDADD = 5'b10111
        } opcode_t;

    Now define decode behavior for our two new instructions by appending two entries at the end
    of the existing ``CoproInstr`` table, and update ``NbInstr`` to the new total number of entries
    (the example already defines 16 instructions, so 16 + 2 = 18):

    .. code-block::

          // RISC-V instructions of the example coprocessor
          parameter int unsigned NbInstr = 18;  // 16 existing + 2 new BCD instructions
          parameter copro_issue_resp_t CoproInstr[NbInstr] = '{
              '{
                  // Custom Nop
                  ...
              },
              ...
              '{
                  // cus_wait rd, rs1, rs2 : rd <= rs1 after rs2[5:0] + 1 cycles
                  ...
                  opcode : WAIT_LONG
              },  // <- add a comma after the previously last entry
              '{
                  // Custom BCDfromBIN : BCDfromBIN rd, rs1
                  instr:32'b0000000_00000_00000_000_00000_0101011, // custom1 opcode
                  mask: 32'b1111111_00000_00000_111_00000_1111111,
                  resp : '{accept : 1'b1, writeback : 1'b1,     // This instruction will write a register
                           register_read : {1'b0, 1'b0, 1'b1}}, // Use rs1 for input
                  opcode : BCDfromBIN
              },
              '{
                  // Custom BCDADD : BCDADD rd, rs1, rs2
                  instr:32'b0000000_00000_00000_001_00000_0101011, // custom1 opcode
                  mask: 32'b1111111_00000_00000_111_00000_1111111,
                  resp : '{accept : 1'b1, writeback : 1'b1,     // This instruction will write a register
                           register_read : {1'b0, 1'b1, 1'b1}}, // Use rs1 and rs2 for input
                  opcode : BCDADD
               }
           };

    The existing compressed instruction table (``NbCompInstr``, ``CoproCompInstr``) can be left
    unchanged, as we do not define new compressed instructions.

    Our two instructions only compute a result from their source registers: they are stateless
    and must not be added to ``is_stateful_op()`` (see step 4).

4. Write execution logic in core/cvxif_example/copro_alu.sv

    ``copro_alu.sv`` keeps the accepted offloaded instructions in an age-ordered table. The table
    already captures, for each instruction, the source operands (``a`` = rs1, ``b`` = rs2,
    ``c`` = rs3), the hart id, the instruction id, the destination register ``rd`` and the write
    enable ``we``; it also handles the commit/kill transactions and the result interface (result,
    hartid, id, rd and we are returned from the table, only after the instruction is committed).
    Adding an instruction therefore only requires describing its computation:

    * ``alu()``: one case item per opcode, computing the result from the operands ``a``, ``b``
      and ``c``. Stateless operations are executed as soon as they are issued (speculatively),
      their result is only returned once committed.
    * ``latency()``: number of extra cycles of a multi-cycle operation (``0``, the default, for a
      single-cycle one, e.g. ``MUL_LONG`` returns ``LongLatency``).
    * ``cvxif_instr_pkg::is_stateful_op()``: operations that read or modify the coprocessor state
      (the accumulator) are only executed once committed, in program order. Their effect is not
      described in ``alu()`` but in the stateful ``case`` of the ``always_comb`` block, next to
      ``ACC_SET`` / ``ACC_ADD``.

    Our BCD instructions are single-cycle and stateless, so only ``alu()`` needs new case items.
    First add helper functions in copro_alu.sv, before ``alu()`` (their names must differ from the
    ``BCDfromBIN`` / ``BCDADD`` opcodes imported from ``cvxif_instr_pkg``):

    .. code-block::

      localparam W = XLEN;
      function automatic logic [W-1:0] bcd_from_bin (logic [W-1:0] bin);
        // Code adapted from https://en.wikipedia.org/wiki/Double_dabble
        logic [W+(W-4)/3:0] bcd = 0;  // initialize with zeros
        bcd[W-1:0] = bin;    // initialize with input vector
        for(int i = 0; i <= W-4; i = i+1)     // iterate on structure depth
          for(int j = 0; j <= i/3; j = j+1)   // iterate on structure width
            if (bcd[W-i+4*j -: 4] > 4)        // if > 4
              bcd[W-i+4*j -: 4] = bcd[W-i+4*j -: 4] + 4'd3; // add 3
        return bcd[W-1:0];
      endfunction
      function automatic logic [W-1:0] bcd_add (logic [W-1:0] x, logic [W-1:0] y);
        logic [W-1:0] sum;   // full sum result
        logic [4:0] tmp = 0; // temporary digit result (could be up to 9+9+8=24)
        logic [3:0] c = 0;   // carry bits
        for(int i = 3; i<W; i = i+4) begin // For each nibble
          tmp = {1'b0,x[i-:4]} + {1'b0,y[i-:4]} + {1'b0,c}; // Add the next nibble with room for overflow
          c = 0;
          for (int j = 0; j < 2; j = j+1)
            if (tmp >= 10) begin // Add one to carry for each "10" in temp.
              c += 1;
              tmp = tmp - 10;   // Leave tmp less than 10.
            end
            sum[i-:4] = tmp[3:0] ;
          end
          return sum;
        endfunction

    Then, in the ``alu()`` function of copro_alu.sv, add one case item per new opcode (before the
    ``default`` item), calling the helpers with the operands ``a`` (rs1) and ``b`` (rs2):

    .. code-block::

      function automatic logic [XLEN-1:0] alu(opcode_t op, logic [XLEN-1:0] a, logic [XLEN-1:0] b,
                                              logic [XLEN-1:0] c);
        unique case (op)
          ADD, ADD_MULTI: return b + a;
          ...
          WAIT_LONG: return a;
          BCDfromBIN: return bcd_from_bin(a);
          BCDADD: return bcd_add(a, b);
          default: return '0;  // NOP
        endcase
      endfunction

    ``latency()`` and ``is_stateful_op()`` are left unchanged (single-cycle, stateless
    instructions). A multi-cycle instruction would add a case item in ``latency()``; an
    instruction using the coprocessor state would be added to ``is_stateful_op()`` and get its
    case item in the stateful ``case`` of the ``always_comb`` block instead of ``alu()``.

    Note: To support new memory operations, the memory interface would be needed
    in this coprocessor to load and store from the main pipeline.  Alternatively,
    one could add a dedicated memory interface to the coprocessor, though care would
    need to be taken for memory coherence and consistency with the data cache.

5. Write a simple test

    For example, add the following to verif/tests/custom/cv_xif/cvxif_macros.h, next to the
    macros of the example instructions (they use the ``.insn`` directive of GNU as):

    .. code-block::

        # CUS_BCDFROMBIN rd, rs1 -> .insn r CUSTOM_1, 0x0, 0x0, rd, rs1, x0
        .macro  cus_bcdfrombin rd, rs1
            .insn r CUSTOM_1, 0x0, 0x0, \rd, \rs1, x0
        .endm
        # CUS_BCDADD rd, rs1, rs2 -> .insn r CUSTOM_1, 0x1, 0x0, rd, rs1, rs2
        .macro  cus_bcdadd rd, rs1, rs2
            .insn r CUSTOM_1, 0x1, 0x0, \rd, \rs1, \rs2
        .endm

    Copy similar test:

    .. code-block::

        cp verif/tests/custom/cv_xif/cvxif_add_nop.S verif/tests/custom/cv_xif/cvxif_bcd.S

    Change the body of the test:

    .. code-block::

        # core of the test

        # Load constant values into a0 and a1
        li a0, 12345678
        li a1, 23456789

        # Transform a0 and a1 into BCD form
        cus_bcdfrombin a0, a0
        cus_bcdfrombin a1, a1

        # Perform BCD add on the operands into a2 and a3
        cus_bcdadd a2, a0, a1
        cus_bcdadd a3, a1, a0

        # (example of) final self-check test
        xor a2, a3, a2
        beqz a2, pass

6. Now build a simulation and run it

    Example:

    Add a ``cvxif_bcd`` entry to verif/tests/testlist_cvxif.yaml, copied from the ``cvxif_add_nop`` one, then compile it and run it on a target with the coprocessor (``CvxifEn``), for instance:

    .. code-block::

        ./cook.py sw-compile-testlist -t cv32a65x -c gcc-15 \
          -l verif/tests/testlist_cvxif.yaml -n cvxif_bcd
        ./cook.py vcs-uvm-comp -t cv32a65x --trace-mode fast
        ./cook.py vcs-uvm-run -t cv32a65x -n cvxif_bcd --trace-mode fast

    The log, the instruction trace and the waveforms are written to build/cv32a65x/simulation/sim_rtl/cvxif_bcd/. See flows/README.md for the other simulators.

    The signals in cvxif_req/cvxif_resp of the core should be useful.

How to program a CV-X-IF coprocessor
------------------------------------
*The team is looking for a contributor to write this section.*
