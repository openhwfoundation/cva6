/*
 * CVA6's 16550 UART at 0x1000_0000 (registers 4 bytes apart). On the KR260
 * it is wired to PS UART0; the A53 bridge passes it to the J4 console.
 */
#ifndef UART_H
#define UART_H

#include <stdint.h>

void uart_init(uint32_t clk_hz, uint32_t baud);
void uart_putc(char c);
void uart_puts(const char *s);
void uart_put_hex(uint64_t v);
void uart_put_dec(uint64_t v);
int uart_getc(void);	/* -1 if nothing received */

#endif
