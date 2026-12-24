/*
 * Load and run from DDR bank 0 at 0x1000_0000, away from CVA6 (bank 1). The
 * range passed mtest; U-Boot (not used here) would sit at 0x7B92_xxxx-0x7FFF_FFFF.
 * CVA6 images are loaded only into bank 1, so they cannot overwrite it.
 */
ENTRY(_start)

MEMORY
{
	ddr (rwx) : ORIGIN = 0x10000000, LENGTH = 1M
}

SECTIONS
{
	.text : {
		KEEP(*(.text.boot))
		*(.text*)
	} > ddr

	.rodata : { *(.rodata*) } > ddr
	.data : { *(.data*) } > ddr

	.bss (NOLOAD) : ALIGN(8) {
		__bss_start = .;
		*(.bss*)
		*(COMMON)
		. = ALIGN(8);
		__bss_end = .;
	} > ddr

	.stack (NOLOAD) : ALIGN(16) {
		. += 16K;
		__stack_top = .;
	} > ddr
}
