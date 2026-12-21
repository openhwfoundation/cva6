/*
 * Entry point for the bare-metal A53 console bridge (loaded by xsdb over JTAG).
 *
 * Works at EL3, EL2 or EL1: after `rst -processor` the core starts at EL3,
 * if loaded on top of a running U-Boot it is at EL2.
 * Turns the MMU and caches off for the current EL, sets up a stack,
 * clears .bss and calls main(current_el).
 */

	.section .text.boot, "ax"
	.global _start
_start:
	msr	daifset, #0xf		/* mask all exceptions */

	/* Only core 0 runs the program; any other core parks. */
	mrs	x0, mpidr_el1
	and	x0, x0, #0xff
	cbnz	x0, park

	/* x19 = current exception level (0..3), kept for main(). */
	mrs	x19, CurrentEL
	lsr	x19, x19, #2

	/* SCTLR bits to clear: M (MMU), A (alignment check), C (D-cache), I (I-cache). */
	mov	x2, #((1 << 12) | (1 << 2) | (1 << 1) | (1 << 0))

	cmp	x19, #3
	b.eq	el3
	cmp	x19, #2
	b.eq	el2
el1:
	mrs	x1, sctlr_el1
	bic	x1, x1, x2
	msr	sctlr_el1, x1
	b	mmu_off
el2:
	mrs	x1, sctlr_el2
	bic	x1, x1, x2
	msr	sctlr_el2, x1
	b	mmu_off
el3:
	mrs	x1, sctlr_el3
	bic	x1, x1, x2
	msr	sctlr_el3, x1
mmu_off:
	isb
	ic	iallu			/* drop any stale instruction-cache lines */
	dsb	sy
	isb

	ldr	x1, =__stack_top
	mov	sp, x1

	/* Zero .bss (start and end are 8-byte aligned by the linker script). */
	ldr	x1, =__bss_start
	ldr	x2, =__bss_end
1:	cmp	x1, x2
	b.hs	2f
	str	xzr, [x1], #8
	b	1b
2:
	mov	x0, x19
	bl	main

park:
	wfe
	b	park
