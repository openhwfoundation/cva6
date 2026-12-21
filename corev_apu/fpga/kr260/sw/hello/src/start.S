/*
 * Entry point for bare-metal programs on CVA6 (KR260), in M-mode.
 *
 * Reached two ways: the bootrom jumps to 0x8000_0000 (a0 = hart id,
 * a1 = device tree), or gdb `load` sets the PC to _start after halting CVA6
 * wherever it was. So nothing is assumed about the state left behind:
 * interrupts off, own trap vector, stack, .bss cleared.
 */

	.section .text.start, "ax"
	.global _start
_start:
	csrw	mie, zero
	csrci	mstatus, 0x8		/* MIE = 0 */
	la	t0, trap_entry
	csrw	mtvec, t0

	la	sp, __stack_top

	/* Zero .bss (start and end are 8-byte aligned by the linker script). */
	la	t0, __bss_start
	la	t1, __bss_end
1:	bgeu	t0, t1, 2f
	sd	zero, 0(t0)
	addi	t0, t0, 8
	j	1b
2:
	call	main
3:	wfi
	j	3b

/* Any trap: report it in C, then stop there. */
	.align	2
trap_entry:
	la	sp, __stack_top
	csrr	a0, mcause
	csrr	a1, mepc
	csrr	a2, mtval
	call	trap_handler
4:	wfi
	j	4b
