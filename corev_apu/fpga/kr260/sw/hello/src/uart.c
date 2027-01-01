#include "uart.h"

#define UART_BASE	0x10000000UL
#define UART_RBR	0x00	/* receive buffer (read) */
#define UART_THR	0x00	/* transmit holding (write) */
#define UART_DLL	0x00	/* divisor low (DLAB = 1) */
#define UART_IER	0x04
#define UART_DLM	0x04	/* divisor high (DLAB = 1) */
#define UART_FCR	0x08
#define UART_LCR	0x0C
#define UART_MCR	0x10
#define UART_LSR	0x14

#define LSR_DATA_READY	0x01
#define LSR_THR_EMPTY	0x20

#define REG8(off)	(*(volatile uint8_t *)(UART_BASE + (off)))

/* Same setup as the bootrom (corev_apu/fpga/src/bootrom/src/uart.c). */
void uart_init(uint32_t clk_hz, uint32_t baud)
{
	uint32_t divisor = clk_hz / (baud << 4);

	REG8(UART_IER) = 0x00;			/* no interrupts */
	REG8(UART_LCR) = 0x80;			/* DLAB = 1 */
	REG8(UART_DLL) = divisor & 0xFF;
	REG8(UART_DLM) = (divisor >> 8) & 0xFF;
	REG8(UART_LCR) = 0x03;			/* 8N1 */
	REG8(UART_FCR) = 0xC7;			/* FIFOs on and cleared */
	REG8(UART_MCR) = 0x20;			/* autoflow */
}

void uart_putc(char c)
{
	while (!(REG8(UART_LSR) & LSR_THR_EMPTY))
		;
	REG8(UART_THR) = (uint8_t)c;
}

void uart_puts(const char *s)
{
	for (; *s; s++) {
		if (*s == '\n')
			uart_putc('\r');
		uart_putc(*s);
	}
}

void uart_put_hex(uint64_t v)
{
	uart_puts("0x");
	for (int i = 60; i >= 0; i -= 4)
		uart_putc("0123456789abcdef"[(v >> i) & 0xF]);
}

void uart_put_dec(uint64_t v)
{
	char buf[21];
	int i = sizeof(buf) - 1;

	buf[i] = '\0';
	do {
		buf[--i] = '0' + v % 10;
		v /= 10;
	} while (v);
	uart_puts(&buf[i]);
}

int uart_getc(void)
{
	if (!(REG8(UART_LSR) & LSR_DATA_READY))
		return -1;
	return REG8(UART_RBR);
}
