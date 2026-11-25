// SPDX-License-Identifier: MIT
/*
 * captest: identify the chips of a Cap on the Cardputer Zero's expansion port,
 * for hwtest. Each check powers what the chip needs through the GPIO character
 * device, holds the lines for the duration of the check, reads an
 * identification register over spidev, prints what it read and releases the
 * lines. The Cap's 5 V supply (ext_5v_out) is switched by hwtest.
 *
 *   captest cc1101    [SPIDEV]   Cap CC1101: CC1101 PARTNUM/VERSION (default /dev/spidev0.1)
 *   captest st25r3916 [SPIDEV]   Cap CC1101: ST25R3916 IC identity (default /dev/spidev0.2)
 *   captest sx1262    [SPIDEV]   Cap LoRa-1262: SX1262 version string (default /dev/spidev0.1)
 *
 * Pins as the vendor's Cap applications use them (gpiochip0 line = BCM GPIO):
 *   Cap CC1101:    GPIO26 POWER_EN (high), CC1101 on CS1, ST25R3916 on CS2 (SPI mode 1)
 *                  (GPIO22, spi0-spidev2-gpio22-overlay, loaded on demand).
 *   Cap LoRa-1262: SX1262 on CS1, GPIO26 NRESET, GPIO22 BUSY, GPIO23 DIO1.
 *
 * Exit status: 0 chip identified, 1 not identified, 2 usage or device error.
 */
#include <errno.h>
#include <fcntl.h>
#include <linux/gpio.h>
#include <linux/spi/spidev.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <time.h>
#include <unistd.h>

#define GPIOCHIP "/dev/gpiochip0"

static void msleep(int ms)
{
	struct timespec ts = { ms / 1000, (long)(ms % 1000) * 1000000L };
	while (nanosleep(&ts, &ts) < 0 && errno == EINTR)
		;
}

/* Request one line; output with an initial value, or input (value < 0). */
static int gpio_line(unsigned int offset, int value)
{
	struct gpio_v2_line_request req;
	int chip = open(GPIOCHIP, O_RDWR | O_CLOEXEC);
	if (chip < 0) {
		fprintf(stderr, "captest: %s: %s\n", GPIOCHIP, strerror(errno));
		return -1;
	}
	memset(&req, 0, sizeof(req));
	req.offsets[0] = offset;
	req.num_lines = 1;
	snprintf(req.consumer, sizeof(req.consumer), "captest");
	if (value >= 0) {
		req.config.flags = GPIO_V2_LINE_FLAG_OUTPUT;
		req.config.num_attrs = 1;
		req.config.attrs[0].attr.id = GPIO_V2_LINE_ATTR_ID_OUTPUT_VALUES;
		req.config.attrs[0].attr.values = value ? 1 : 0;
		req.config.attrs[0].mask = 1;
	} else {
		req.config.flags = GPIO_V2_LINE_FLAG_INPUT;
	}
	if (ioctl(chip, GPIO_V2_GET_LINE_IOCTL, &req) < 0) {
		fprintf(stderr, "captest: GPIO%u: %s\n", offset, strerror(errno));
		close(chip);
		return -1;
	}
	close(chip);
	return req.fd;
}

static int gpio_set(int fd, int value)
{
	struct gpio_v2_line_values v = { .bits = value ? 1 : 0, .mask = 1 };
	return ioctl(fd, GPIO_V2_LINE_SET_VALUES_IOCTL, &v);
}

static int gpio_get(int fd)
{
	struct gpio_v2_line_values v = { .bits = 0, .mask = 1 };
	if (ioctl(fd, GPIO_V2_LINE_GET_VALUES_IOCTL, &v) < 0)
		return -1;
	return (int)(v.bits & 1);
}

static int spi_open(const char *path, uint32_t hz, uint8_t mode)
{
	uint8_t bits = 8;
	int fd = open(path, O_RDWR | O_CLOEXEC);
	if (fd < 0) {
		fprintf(stderr, "captest: %s: %s\n", path, strerror(errno));
		return -1;
	}
	if (ioctl(fd, SPI_IOC_WR_MODE, &mode) < 0 || ioctl(fd, SPI_IOC_WR_BITS_PER_WORD, &bits) < 0 ||
	    ioctl(fd, SPI_IOC_WR_MAX_SPEED_HZ, &hz) < 0) {
		fprintf(stderr, "captest: %s: setup: %s\n", path, strerror(errno));
		close(fd);
		return -1;
	}
	return fd;
}

static int spi_xfer(int fd, const uint8_t *tx, uint8_t *rx, unsigned int len, uint32_t hz)
{
	struct spi_ioc_transfer t;
	memset(&t, 0, sizeof(t));
	t.tx_buf = (unsigned long)tx;
	t.rx_buf = (unsigned long)rx;
	t.len = len;
	t.speed_hz = hz;
	t.bits_per_word = 8;
	return ioctl(fd, SPI_IOC_MESSAGE(1), &t) < 0 ? -1 : 0;
}

/* CC1101: SRES strobe, then the PARTNUM (0x30) and VERSION (0x31) status
 * registers (status registers are read with the burst bit: 0xC0 | addr). */
static int cc1101(const char *dev)
{
	const uint32_t hz = 500000;
	int pwr = gpio_line(26, 1), spi, i, ok = 0;
	uint8_t part = 0, ver = 0;
	if (pwr < 0)
		return 2;
	msleep(20);
	spi = spi_open(dev, hz, SPI_MODE_0);
	if (spi < 0) {
		close(pwr);
		return 2;
	}
	{
		uint8_t tx[1] = { 0x30 }, rx[1];
		spi_xfer(spi, tx, rx, 1, hz);
	}
	msleep(150);
	for (i = 0; i < 10 && !ok; i++) {
		uint8_t tx[2] = { 0xF0, 0 }, rx[2] = { 0, 0 };
		spi_xfer(spi, tx, rx, 2, hz);
		part = rx[1];
		tx[0] = 0xF1;
		rx[1] = 0;
		spi_xfer(spi, tx, rx, 2, hz);
		ver = rx[1];
		/* VERSION values seen on CC1101 parts (as the vendor's driver accepts). */
		ok = ver == 0x04 || ver == 0x14 || ver == 0x20 || ver == 0x3F || ver == 0x94 || ver == 0xBF ||
		     ver == 0xFC;
		if (!ok)
			msleep(20);
	}
	printf("cc1101 PARTNUM=0x%02X VERSION=0x%02X\n", part, ver);
	close(spi);
	close(pwr);
	return ok ? 0 : 1;
}

/* ST25R3916 (SPI mode 1): register read is 0x40 | addr; IC identity (0x3F) bits 7:3 = 00101. */
static int st25r3916(const char *dev)
{
	const uint32_t hz = 1000000;
	int pwr = gpio_line(26, 1), spi, i, ok = 0;
	uint8_t id = 0;
	if (pwr < 0)
		return 2;
	msleep(20);
	spi = spi_open(dev, hz, SPI_MODE_1);
	if (spi < 0) {
		close(pwr);
		return 2;
	}
	for (i = 0; i < 5 && !ok; i++) {
		uint8_t tx[2] = { 0x40 | 0x3F, 0 }, rx[2] = { 0, 0 };
		spi_xfer(spi, tx, rx, 2, hz);
		id = rx[1];
		ok = (id & 0xF8) == 0x28;
		if (!ok)
			msleep(20);
	}
	printf("st25r3916 identity=0x%02X type=0x%02X revision=%u\n", id, (id & 0xF8) >> 3, id & 0x07);
	close(spi);
	close(pwr);
	return ok ? 0 : 1;
}

/* SX1262: reset, wait for BUSY low, ReadRegister (0x1D) at 0x0320: the
 * firmware version string ("SX1261 ..." / "SX126x ...", as RadioLib checks). */
static int sx1262(const char *dev)
{
	const uint32_t hz = 1000000;
	int rst = gpio_line(26, 0), busy, spi, i, ok;
	const char *busy_state = "n/a";
	uint8_t tx[20] = { 0x1D, 0x03, 0x20, 0x00 }, rx[20];
	char ver[17];
	if (rst < 0)
		return 2;
	busy = gpio_line(22, -1);
	msleep(2);
	gpio_set(rst, 1);
	if (busy < 0) {
		msleep(10);
	} else {
		busy_state = "stuck";
		for (i = 0; i < 100; i++) {
			if (gpio_get(busy) == 0) {
				busy_state = "low";
				break;
			}
			msleep(1);
		}
	}
	spi = spi_open(dev, hz, SPI_MODE_0);
	if (spi < 0) {
		close(rst);
		if (busy >= 0)
			close(busy);
		return 2;
	}
	memset(rx, 0, sizeof(rx));
	spi_xfer(spi, tx, rx, sizeof(tx), hz);
	for (i = 0; i < 16; i++)
		ver[i] = (rx[4 + i] >= 0x20 && rx[4 + i] < 0x7F) ? (char)rx[4 + i] : '.';
	ver[16] = '\0';
	ok = strstr(ver, "SX126") != NULL;
	printf("sx1262 busy=%s version=\"%s\"\n", busy_state, ver);
	close(spi);
	close(rst);
	if (busy >= 0)
		close(busy);
	return ok ? 0 : 1;
}

int main(int argc, char **argv)
{
	if (argc >= 2 && !strcmp(argv[1], "cc1101"))
		return cc1101(argc > 2 ? argv[2] : "/dev/spidev0.1");
	if (argc >= 2 && !strcmp(argv[1], "st25r3916"))
		return st25r3916(argc > 2 ? argv[2] : "/dev/spidev0.2");
	if (argc >= 2 && !strcmp(argv[1], "sx1262"))
		return sx1262(argc > 2 ? argv[2] : "/dev/spidev0.1");
	fprintf(stderr, "usage: captest cc1101|st25r3916|sx1262 [SPIDEV]\n");
	return 2;
}
