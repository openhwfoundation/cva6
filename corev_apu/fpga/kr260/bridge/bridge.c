/*
 * CVA6 console bridge on the KR260 PS (Cortex-A53 #0, bare metal).
 *
 * CVA6's 16550 UART is wired inside the chip to PS UART0 (EMIO); the J4
 * console (USB interface 1 of J4) is PS UART1 (MIO 36..37). This program copies bytes
 * both ways by polling the two Cadence UARTs:
 *
 *   CVA6 tx -> UART0 rx  ==>  UART1 tx -> host terminal
 *   host    -> UART1 rx  ==>  UART0 tx -> CVA6 rx
 *
 * Built with -DUART0_LOOPBACK (make LOOPBACK=1), UART0 runs in local
 * loopback: what is typed on the console comes back through UART0, which
 * tests the whole bridge without CVA6 or a bitstream.
 *
 * Both UARTs run at 115200 8N1 (CVA6 bootrom UART_BITRATE) from their 100 MHz
 * reference clocks set by psu_init. Counters can be read over JTAG
 * (xsdb: `print to_console`, `print to_cva6`).
 */
#include <stdint.h>

#define UART0_BASE	0xFF000000UL	/* EMIO, to CVA6 */
#define UART1_BASE	0xFF010000UL	/* MIO 36..37, J4 console */

#define UART_CR		0x00		/* control */
#define UART_MR		0x04		/* mode */
#define UART_BAUDGEN	0x18		/* baud rate generator */
#define UART_SR		0x2C		/* channel status */
#define UART_FIFO	0x30		/* TX/RX FIFO */
#define UART_BAUDDIV	0x34		/* baud rate divider */

#define UART_MR_LOCAL_LOOPBACK	(2u << 8)	/* MR.CHMODE */

#define UART_SR_RXEMPTY	(1u << 1)
#define UART_SR_TXEMPTY	(1u << 3)
#define UART_SR_TXFULL	(1u << 4)

#define REG32(addr)	(*(volatile uint32_t *)(addr))

volatile uint64_t to_console;		/* bytes CVA6 -> host */
volatile uint64_t to_cva6;		/* bytes host -> CVA6 */
volatile uint32_t bridge_status;	/* 0xB41D6E00 once the loop runs,
					   0xB41DDEAD if UART0 is dead */

/* 115200 8N1 from a 100 MHz reference: 100e6 / (124 * (6 + 1)) = 115207 baud */
static void uart_init(uintptr_t u)
{
	REG32(u + UART_CR) = 0x28;	/* TX and RX disabled */
	REG32(u + UART_MR) = 0x20;	/* 8 data bits, no parity, 1 stop bit */
	REG32(u + UART_BAUDGEN) = 124;
	REG32(u + UART_BAUDDIV) = 6;
	REG32(u + UART_CR) = 0x17;	/* reset TX/RX FIFOs, enable TX and RX */
}

static int uart_rx_ready(uintptr_t u)
{
	return !(REG32(u + UART_SR) & UART_SR_RXEMPTY);
}

static void uart_putc(uintptr_t u, char c)
{
	while (REG32(u + UART_SR) & UART_SR_TXFULL)
		;
	REG32(u + UART_FIFO) = (uint32_t)c;
}

static void uart_puts(uintptr_t u, const char *s)
{
	for (; *s; s++) {
		if (*s == '\n')
			uart_putc(u, '\r');
		uart_putc(u, *s);
	}
}

static void uart_flush(uintptr_t u)
{
	while (!(REG32(u + UART_SR) & UART_SR_TXEMPTY))
		;
}

int main(uint64_t current_el)
{
	(void)current_el;

	/* UART1 first, so the banner is readable even if UART0 misbehaves.
	 * Re-initialising UART1 is harmless when xsdb or U-Boot already did. */
	uart_init(UART1_BASE);
	uart_puts(UART1_BASE, "\n[kr260 bridge] CVA6 console: PS UART0 (EMIO) <-> UART1 (J4), 115200 8N1\n");
	uart_flush(UART1_BASE);
	uart_init(UART0_BASE);
	/* A UART held in reset or without a clock reads as all zeros, and SR = 0
	 * means "RX not empty": the loop below would flood the console with NULs.
	 * Happens when psu_init does not enable UART0 (PS design without it). */
	if (REG32(UART0_BASE + UART_BAUDGEN) != 124) {
		bridge_status = 0xB41DDEAD;
		uart_puts(UART1_BASE, "[kr260 bridge] ERROR: UART0 not responding (clock off or held in reset?)\n"
			  "[kr260 bridge] Check that psu_init enables UART0 on EMIO. Stopped.\n");
		for (;;)
			;
	}
#ifdef UART0_LOOPBACK
	REG32(UART0_BASE + UART_MR) |= UART_MR_LOCAL_LOOPBACK;
	uart_puts(UART1_BASE, "[kr260 bridge] UART0 in local loopback: typed characters should echo\n");
#endif

	bridge_status = 0xB41D6E00;
	for (;;) {
		if (uart_rx_ready(UART0_BASE)) {
			uart_putc(UART1_BASE, (char)REG32(UART0_BASE + UART_FIFO));
			to_console++;
		}
		if (uart_rx_ready(UART1_BASE)) {
			uart_putc(UART0_BASE, (char)REG32(UART1_BASE + UART_FIFO));
			to_cva6++;
		}
	}
}
