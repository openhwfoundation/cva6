/*
 * CVA6 hello world on the KR260 (bare metal, M-mode, runs from DRAM).
 *
 * Prints a banner and a few CSRs, then once a second a tick line; typed
 * characters are echoed back. Tests the program load (gdb or the PS), the
 * UART in both directions through the A53 bridge, and the cycle counter.
 */
#include <stdint.h>
#include "uart.h"

#ifndef CLK_HZ				/* CVA6 clock, set by the Makefile */
#define CLK_HZ		76923076u
#endif
#define UART_BAUD	115200u

#define read_csr(reg) ({ uint64_t v; __asm__ volatile ("csrr %0, " #reg : "=r"(v)); v; })

volatile uint64_t ticks;	/* readable from gdb: print ticks */

void trap_handler(uint64_t mcause, uint64_t mepc, uint64_t mtval)
{
	uart_puts("\n[cva6_hello] TRAP mcause=");
	uart_put_hex(mcause);
	uart_puts(" mepc=");
	uart_put_hex(mepc);
	uart_puts(" mtval=");
	uart_put_hex(mtval);
	uart_puts("\n");
}

int main(void)
{
	uart_init(CLK_HZ, UART_BAUD);
	uart_puts("\n[cva6_hello] Hello from CVA6 on the KR260\n");
	uart_puts("[cva6_hello] misa    = ");
	uart_put_hex(read_csr(misa));
	uart_puts("\n[cva6_hello] mhartid = ");
	uart_put_dec(read_csr(mhartid));
	uart_puts("\n[cva6_hello] marchid = ");
	uart_put_dec(read_csr(marchid));
	uart_puts("  (3 = CVA6)\n[cva6_hello] type to echo\n");

	uint64_t next = read_csr(mcycle) + CLK_HZ;
	for (;;) {
		int c = uart_getc();
		if (c >= 0) {
			uart_puts("[cva6_hello] got '");
			uart_putc((char)c);
			uart_puts("'\n");
		}
		if ((int64_t)(read_csr(mcycle) - next) >= 0) {
			next += CLK_HZ;
			ticks++;
			uart_puts("[cva6_hello] tick ");
			uart_put_dec(ticks);
			uart_puts("\n");
		}
	}
}
