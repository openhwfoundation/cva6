/*
 * CVA6 DRAM on the KR260: 0x8000_0000, 2 GiB (PS DDR bank 1). The bootrom
 * jumps to the start of it.
 */
OUTPUT_ARCH(riscv)
ENTRY(_start)

MEMORY
{
	dram (rwx) : ORIGIN = 0x80000000, LENGTH = 0x80000000
}

SECTIONS
{
	.text : {
		KEEP(*(.text.start))
		*(.text*)
	} > dram

	.rodata : { *(.rodata*) *(.srodata*) } > dram
	.data : { *(.data*) *(.sdata*) } > dram

	.bss (NOLOAD) : ALIGN(8) {
		__bss_start = .;
		*(.bss*)
		*(.sbss*)
		*(COMMON)
		. = ALIGN(8);
		__bss_end = .;
	} > dram

	.stack (NOLOAD) : ALIGN(16) {
		. += 64K;
		__stack_top = .;
	} > dram
}
