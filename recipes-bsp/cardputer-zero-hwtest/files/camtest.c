// SPDX-License-Identifier: MIT
/*
 * camtest: capture from the Cardputer Zero camera (IMX219 on unicam) with
 * plain V4L2, for hwtest. unicam runs media-controller-centric: the sensor is
 * configured on its subdevice node (format, test pattern, exposure, gain) and
 * the video node is set to the matching pixel format. No libcamera: the frames are raw Bayer, converted
 * here to a half-resolution RGB image (one pixel per 2x2 Bayer quad).
 *
 *   camtest -l                      describe the device, formats, test patterns
 *   camtest -n 10 -p "Color Bars"   stream the sensor's test pattern, check it
 *   camtest -a -t 10 -f /dev/fb0    preview on the LCD for 10 s (simple AE/AWB)
 *   camtest -a -n 30 -o out.ppm     save the last frame as a PPM picture
 *
 * Options: -d /dev/videoN (default: first unicam capture node), -W/-H size
 * (default 640x480, the driver picks the nearest mode).
 * Prints key=value lines. Exit 0 if every frame arrived (and, with -p, the
 * pattern looks like vertical bars), 1 if not, 2 on a setup error.
 */
#include <ctype.h>
#include <errno.h>
#include <fcntl.h>
#include <linux/fb.h>
#include <linux/kd.h>
#include <linux/media-bus-format.h>
#include <linux/v4l2-subdev.h>
#include <linux/videodev2.h>
#include <math.h>
#include <poll.h>
#include <signal.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/mman.h>
#include <time.h>
#include <unistd.h>

#define NBUF 4

static volatile sig_atomic_t stop;
static void on_signal(int s) { (void)s; stop = 1; }

static int xioctl(int fd, unsigned long req, void *arg)
{
	int r;
	do r = ioctl(fd, req, arg); while (r < 0 && errno == EINTR);
	return r;
}

static double now(void)
{
	struct timespec ts;
	clock_gettime(CLOCK_MONOTONIC, &ts);
	return ts.tv_sec + ts.tv_nsec / 1e9;
}

static const char *fourcc(uint32_t f)
{
	static char s[5];
	for (int i = 0; i < 4; i++) {
		char c = (char)((f >> (8 * i)) & 0xff);
		s[i] = isprint((unsigned char)c) ? c : '.';
	}
	s[4] = 0;
	return s;
}

/* Bayer formats this program decodes. kind: 8 = 8-bit, 10/12 = CSI-2 packed,
 * 16 = little-endian 16-bit container holding 'bits' bits. */
struct bayer { uint32_t fmt; const char *order; int kind; int bits; };
static const struct bayer formats[] = {
	{ V4L2_PIX_FMT_SBGGR8, "BGGR", 8, 8 },   { V4L2_PIX_FMT_SGBRG8, "GBRG", 8, 8 },
	{ V4L2_PIX_FMT_SGRBG8, "GRBG", 8, 8 },   { V4L2_PIX_FMT_SRGGB8, "RGGB", 8, 8 },
	{ V4L2_PIX_FMT_SBGGR10P, "BGGR", 10, 10 }, { V4L2_PIX_FMT_SGBRG10P, "GBRG", 10, 10 },
	{ V4L2_PIX_FMT_SGRBG10P, "GRBG", 10, 10 }, { V4L2_PIX_FMT_SRGGB10P, "RGGB", 10, 10 },
	{ V4L2_PIX_FMT_SBGGR12P, "BGGR", 12, 12 }, { V4L2_PIX_FMT_SGBRG12P, "GBRG", 12, 12 },
	{ V4L2_PIX_FMT_SGRBG12P, "GRBG", 12, 12 }, { V4L2_PIX_FMT_SRGGB12P, "RGGB", 12, 12 },
	{ V4L2_PIX_FMT_SBGGR10, "BGGR", 16, 10 }, { V4L2_PIX_FMT_SGBRG10, "GBRG", 16, 10 },
	{ V4L2_PIX_FMT_SGRBG10, "GRBG", 16, 10 }, { V4L2_PIX_FMT_SRGGB10, "RGGB", 16, 10 },
	{ V4L2_PIX_FMT_SBGGR12, "BGGR", 16, 12 }, { V4L2_PIX_FMT_SGBRG12, "GBRG", 16, 12 },
	{ V4L2_PIX_FMT_SGRBG12, "GRBG", 16, 12 }, { V4L2_PIX_FMT_SRGGB12, "RGGB", 16, 12 },
	{ V4L2_PIX_FMT_SBGGR16, "BGGR", 16, 16 }, { V4L2_PIX_FMT_SGBRG16, "GBRG", 16, 16 },
	{ V4L2_PIX_FMT_SGRBG16, "GRBG", 16, 16 }, { V4L2_PIX_FMT_SRGGB16, "RGGB", 16, 16 },
};

/* sensor bus code -> unicam pixel format (packed for 10/12 bit) */
static const struct { uint32_t code, fmt; } bus2pix[] = {
	{ MEDIA_BUS_FMT_SBGGR8_1X8, V4L2_PIX_FMT_SBGGR8 },     { MEDIA_BUS_FMT_SGBRG8_1X8, V4L2_PIX_FMT_SGBRG8 },
	{ MEDIA_BUS_FMT_SGRBG8_1X8, V4L2_PIX_FMT_SGRBG8 },     { MEDIA_BUS_FMT_SRGGB8_1X8, V4L2_PIX_FMT_SRGGB8 },
	{ MEDIA_BUS_FMT_SBGGR10_1X10, V4L2_PIX_FMT_SBGGR10P }, { MEDIA_BUS_FMT_SGBRG10_1X10, V4L2_PIX_FMT_SGBRG10P },
	{ MEDIA_BUS_FMT_SGRBG10_1X10, V4L2_PIX_FMT_SGRBG10P }, { MEDIA_BUS_FMT_SRGGB10_1X10, V4L2_PIX_FMT_SRGGB10P },
	{ MEDIA_BUS_FMT_SBGGR12_1X12, V4L2_PIX_FMT_SBGGR12P }, { MEDIA_BUS_FMT_SGBRG12_1X12, V4L2_PIX_FMT_SGBRG12P },
	{ MEDIA_BUS_FMT_SGRBG12_1X12, V4L2_PIX_FMT_SGRBG12P }, { MEDIA_BUS_FMT_SRGGB12_1X12, V4L2_PIX_FMT_SRGGB12P },
};
static uint32_t bus_to_pix(uint32_t code)
{
	for (size_t i = 0; i < sizeof(bus2pix) / sizeof(bus2pix[0]); i++)
		if (bus2pix[i].code == code)
			return bus2pix[i].fmt;
	return 0;
}

/* The camera sensor's subdevice node: /dev/v4l-subdevN whose name has "imx219". */
static int open_sensor(char *path, size_t len)
{
	for (int i = 0; i < 64; i++) {
		char p[96], name[64] = "";
		snprintf(p, sizeof(p), "/sys/class/video4linux/v4l-subdev%d/name", i);
		FILE *f = fopen(p, "r");
		if (!f)
			continue;
		if (!fgets(name, sizeof(name), f))
			name[0] = 0;
		fclose(f);
		name[strcspn(name, "\n")] = 0;
		if (!strstr(name, "imx219"))
			continue;
		snprintf(path, len, "/dev/v4l-subdev%d", i);
		int fd = open(path, O_RDWR);
		if (fd >= 0)
			printf("sensor=%s name=%s\n", path, name);
		return fd;
	}
	return -1;
}

static const struct bayer *find_bayer(uint32_t f)
{
	for (size_t i = 0; i < sizeof(formats) / sizeof(formats[0]); i++)
		if (formats[i].fmt == f)
			return &formats[i];
	return NULL;
}

/* 8 most significant bits of sample x of a row */
static inline unsigned get8(const struct bayer *b, const uint8_t *row, unsigned x)
{
	switch (b->kind) {
	case 8:  return row[x];
	case 10: return row[(x / 4) * 5 + x % 4];
	case 12: return row[(x / 2) * 3 + x % 2];
	default: return (unsigned)((row[2 * x] | (row[2 * x + 1] << 8)) >> (b->bits - 8)) & 0xff;
	}
}

/* --- device --- */
static int open_capture(const char *want, char *path, size_t len)
{
	for (int i = 0; i < 64; i++) {
		char p[32];
		if (want)
			snprintf(p, sizeof(p), "%s", want);
		else
			snprintf(p, sizeof(p), "/dev/video%d", i);
		int fd = open(p, O_RDWR);
		if (fd >= 0) {
			struct v4l2_capability cap = { 0 };
			if (xioctl(fd, VIDIOC_QUERYCAP, &cap) == 0) {
				uint32_t c = (cap.capabilities & V4L2_CAP_DEVICE_CAPS) ? cap.device_caps : cap.capabilities;
				if (want || (strstr((char *)cap.driver, "unicam") && (c & V4L2_CAP_VIDEO_CAPTURE)
					     && (c & V4L2_CAP_STREAMING))) {
					printf("device=%s driver=%s card=%s\n", p, cap.driver, cap.card);
					snprintf(path, len, "%s", p);
					return fd;
				}
			}
			close(fd);
		}
		if (want)
			break;
	}
	return -1;
}

/* Index of the first menu entry of control id containing name (case
 * insensitive), -1 if none. Prints the menu when list is set. */
static int menu_find(int fd, uint32_t id, const char *name, int list)
{
	struct v4l2_queryctrl q = { .id = id };
	if (xioctl(fd, VIDIOC_QUERYCTRL, &q) < 0 || q.type != V4L2_CTRL_TYPE_MENU)
		return -1;
	int found = -1;
	for (int i = q.minimum; i <= q.maximum; i++) {
		struct v4l2_querymenu m = { .id = id, .index = (uint32_t)i };
		if (xioctl(fd, VIDIOC_QUERYMENU, &m) < 0)
			continue;
		if (list)
			printf("test_pattern[%d]=%s\n", i, m.name);
		if (found < 0 && name && strcasestr((char *)m.name, name))
			found = i;
	}
	return found;
}

static int set_ctrl(int fd, uint32_t id, int v)
{
	struct v4l2_control c = { .id = id, .value = v };
	return xioctl(fd, VIDIOC_S_CTRL, &c);
}

static int ctrl_range(int fd, uint32_t id, int *min, int *max, int *step)
{
	struct v4l2_queryctrl q = { .id = id };
	if (xioctl(fd, VIDIOC_QUERYCTRL, &q) < 0 || (q.flags & V4L2_CTRL_FLAG_DISABLED))
		return -1;
	*min = q.minimum; *max = q.maximum; *step = q.step > 0 ? q.step : 1;
	return 0;
}

/* --- framebuffer --- */
struct fb {
	int fd;
	uint8_t *mem;
	size_t len;
	struct fb_var_screeninfo v;
	struct fb_fix_screeninfo f;
};

static int fb_open(struct fb *fb, const char *dev)
{
	fb->fd = open(dev, O_RDWR);
	if (fb->fd < 0)
		return -1;
	if (xioctl(fb->fd, FBIOGET_VSCREENINFO, &fb->v) < 0 || xioctl(fb->fd, FBIOGET_FSCREENINFO, &fb->f) < 0
	    || (fb->v.bits_per_pixel != 16 && fb->v.bits_per_pixel != 32))
		return -1;
	fb->len = fb->f.smem_len;
	fb->mem = mmap(NULL, fb->len, PROT_READ | PROT_WRITE, MAP_SHARED, fb->fd, 0);
	if (fb->mem == MAP_FAILED)
		return -1;
	memset(fb->mem, 0, fb->len);
	printf("fb=%s %ux%u %ubpp\n", dev, fb->v.xres, fb->v.yres, fb->v.bits_per_pixel);
	return 0;
}

static inline uint32_t fb_pixel(const struct fb *fb, unsigned r, unsigned g, unsigned b)
{
	const struct fb_var_screeninfo *v = &fb->v;
	return ((r >> (8 - v->red.length)) << v->red.offset) | ((g >> (8 - v->green.length)) << v->green.offset)
	       | ((b >> (8 - v->blue.length)) << v->blue.offset);
}

/* Fit the w x h RGB image into the screen, keeping its aspect ratio. */
static void fb_draw(struct fb *fb, const uint8_t *rgb, unsigned w, unsigned h)
{
	unsigned W = fb->v.xres, H = fb->v.yres, tw = W, th = (unsigned)((uint64_t)W * h / w);
	if (th > H) { th = H; tw = (unsigned)((uint64_t)H * w / h); }
	unsigned ox = (W - tw) / 2, oy = (H - th) / 2, bpp = fb->v.bits_per_pixel / 8;
	for (unsigned y = 0; y < th; y++) {
		const uint8_t *src = rgb + (size_t)(y * h / th) * w * 3;
		uint8_t *dst = fb->mem + (size_t)(oy + y + fb->v.yoffset) * fb->f.line_length + (size_t)ox * bpp;
		for (unsigned x = 0; x < tw; x++) {
			const uint8_t *p = src + (size_t)(x * w / tw) * 3;
			uint32_t px = fb_pixel(fb, p[0], p[1], p[2]);
			if (bpp == 2)
				((uint16_t *)dst)[x] = (uint16_t)px;
			else
				((uint32_t *)dst)[x] = px;
		}
	}
}

static int tty_graphics = 0;
static void console_text(void)
{
	if (tty_graphics)
		ioctl(STDIN_FILENO, KDSETMODE, KD_TEXT);
	tty_graphics = 0;
}

static void usage(void)
{
	fprintf(stderr, "usage: camtest [-l] [-d /dev/videoN] [-W w -H h] [-n frames] [-t seconds]\n"
			"               [-p pattern] [-a] [-o out.ppm] [-f /dev/fbN]\n");
	exit(2);
}

int main(int argc, char **argv)
{
	const char *dev = NULL, *pattern = NULL, *ppm = NULL, *fbdev = NULL;
	unsigned want_w = 640, want_h = 480;
	int nframes = 10, list = 0, ae = 0;
	double seconds = 0;
	int c;
	while ((c = getopt(argc, argv, "ld:W:H:n:t:p:ao:f:")) != -1) {
		switch (c) {
		case 'l': list = 1; break;
		case 'd': dev = optarg; break;
		case 'W': want_w = (unsigned)atoi(optarg); break;
		case 'H': want_h = (unsigned)atoi(optarg); break;
		case 'n': nframes = atoi(optarg); break;
		case 't': seconds = atof(optarg); break;
		case 'p': pattern = optarg; break;
		case 'a': ae = 1; break;
		case 'o': ppm = optarg; break;
		case 'f': fbdev = optarg; break;
		default: usage();
		}
	}
	setvbuf(stdout, NULL, _IOLBF, 0);
	struct sigaction sa = { .sa_handler = on_signal };
	sigaction(SIGINT, &sa, NULL);
	sigaction(SIGTERM, &sa, NULL);
	sigaction(SIGHUP, &sa, NULL);

	char path[64];
	int fd = open_capture(dev, path, sizeof(path));
	if (fd < 0) {
		printf("error=no unicam capture device\n");
		return 2;
	}

	char spath[64];
	int sfd = open_sensor(spath, sizeof(spath));
	int cfd = sfd >= 0 ? sfd : fd; /* controls live on the sensor in MC mode */

	if (list) {
		struct v4l2_fmtdesc d = { .type = V4L2_BUF_TYPE_VIDEO_CAPTURE };
		for (d.index = 0; xioctl(fd, VIDIOC_ENUM_FMT, &d) == 0; d.index++)
			printf("format[%u]=%s %s%s\n", d.index, fourcc(d.pixelformat), d.description,
			       find_bayer(d.pixelformat) ? "" : " (not decoded)");
		menu_find(cfd, V4L2_CID_TEST_PATTERN, NULL, 1);
		if (sfd >= 0) {
			struct v4l2_subdev_mbus_code_enum ce = { .pad = 0, .which = V4L2_SUBDEV_FORMAT_ACTIVE };
			for (ce.index = 0; xioctl(sfd, VIDIOC_SUBDEV_ENUM_MBUS_CODE, &ce) == 0; ce.index++)
				printf("sensor_code[%u]=0x%04x\n", ce.index, ce.code);
		}
	}

	/* sensor first (media-controller mode): keep its Bayer code, set the size */
	uint32_t want_fmt = 0;
	if (sfd >= 0) {
		struct v4l2_subdev_format sf = { .which = V4L2_SUBDEV_FORMAT_ACTIVE, .pad = 0 };
		if (xioctl(sfd, VIDIOC_SUBDEV_G_FMT, &sf) < 0) {
			printf("error=SUBDEV_G_FMT: %s\n", strerror(errno));
			return 2;
		}
		if (!bus_to_pix(sf.format.code)) {
			struct v4l2_subdev_mbus_code_enum ce = { .pad = 0, .which = V4L2_SUBDEV_FORMAT_ACTIVE };
			for (ce.index = 0; xioctl(sfd, VIDIOC_SUBDEV_ENUM_MBUS_CODE, &ce) == 0; ce.index++)
				if (bus_to_pix(ce.code)) {
					sf.format.code = ce.code;
					break;
				}
		}
		sf.format.width = want_w;
		sf.format.height = want_h;
		sf.format.field = V4L2_FIELD_NONE;
		if (xioctl(sfd, VIDIOC_SUBDEV_S_FMT, &sf) < 0) {
			printf("error=SUBDEV_S_FMT: %s\n", strerror(errno));
			return 2;
		}
		want_w = sf.format.width;
		want_h = sf.format.height;
		want_fmt = bus_to_pix(sf.format.code);
		printf("sensor_format=%ux%u code=0x%04x\n", sf.format.width, sf.format.height, sf.format.code);
		if (!want_fmt) {
			printf("error=sensor bus format 0x%04x not handled\n", sf.format.code);
			return 2;
		}
	}

	/* format: keep the current Bayer format if decodable, else the first decodable one */
	struct v4l2_format fmt = { .type = V4L2_BUF_TYPE_VIDEO_CAPTURE };
	if (xioctl(fd, VIDIOC_G_FMT, &fmt) < 0) {
		printf("error=G_FMT: %s\n", strerror(errno));
		return 2;
	}
	if (want_fmt)
		fmt.fmt.pix.pixelformat = want_fmt;
	else if (!find_bayer(fmt.fmt.pix.pixelformat)) {
		struct v4l2_fmtdesc d = { .type = V4L2_BUF_TYPE_VIDEO_CAPTURE };
		for (d.index = 0; xioctl(fd, VIDIOC_ENUM_FMT, &d) == 0; d.index++)
			if (find_bayer(d.pixelformat)) {
				fmt.fmt.pix.pixelformat = d.pixelformat;
				break;
			}
	}
	fmt.fmt.pix.width = want_w;
	fmt.fmt.pix.height = want_h;
	fmt.fmt.pix.field = V4L2_FIELD_NONE;
	fmt.fmt.pix.bytesperline = 0;
	if (xioctl(fd, VIDIOC_S_FMT, &fmt) < 0) {
		printf("error=S_FMT: %s\n", strerror(errno));
		return 2;
	}
	const struct v4l2_pix_format *pf = &fmt.fmt.pix;
	const struct bayer *bay = find_bayer(pf->pixelformat);
	printf("format=%ux%u fourcc=%s bpl=%u size=%u\n", pf->width, pf->height, fourcc(pf->pixelformat),
	       pf->bytesperline, pf->sizeimage);
	if (!bay) {
		printf("error=no Bayer format this program decodes\n");
		return 2;
	}
	if (want_fmt && (pf->pixelformat != want_fmt || pf->width != want_w || pf->height != want_h)) {
		printf("error=video node format does not match the sensor (%ux%u %s)\n", want_w, want_h, fourcc(want_fmt));
		return 2;
	}
	if (list)
		return 0;

	int tp = -1;
	if (pattern) {
		tp = menu_find(cfd, V4L2_CID_TEST_PATTERN, pattern, 0);
		if (tp < 0 || set_ctrl(cfd, V4L2_CID_TEST_PATTERN, tp) < 0) {
			printf("error=test pattern '%s' not available\n", pattern);
			return 2;
		}
		printf("test_pattern=%d\n", tp);
	}

	/* exposure: longest; analogue gain: adjusted per frame (simple AE) */
	int gmin = 0, gmax = 0, gstep = 1, gain = 0, have_gain = 0;
	if (ae) {
		int emin, emax, estep;
		if (ctrl_range(cfd, V4L2_CID_EXPOSURE, &emin, &emax, &estep) == 0)
			set_ctrl(cfd, V4L2_CID_EXPOSURE, emax);
		if (ctrl_range(cfd, V4L2_CID_ANALOGUE_GAIN, &gmin, &gmax, &gstep) == 0) {
			have_gain = 1;
			gain = gmin + (gmax - gmin) / 4;
			set_ctrl(cfd, V4L2_CID_ANALOGUE_GAIN, gain);
		}
	}

	struct v4l2_requestbuffers rb = { .count = NBUF, .type = V4L2_BUF_TYPE_VIDEO_CAPTURE, .memory = V4L2_MEMORY_MMAP };
	if (xioctl(fd, VIDIOC_REQBUFS, &rb) < 0 || rb.count < 2) {
		printf("error=REQBUFS: %s\n", strerror(errno));
		return 2;
	}
	void *mem[NBUF];
	size_t mlen[NBUF];
	for (unsigned i = 0; i < rb.count && i < NBUF; i++) {
		struct v4l2_buffer b = { .type = rb.type, .memory = rb.memory, .index = i };
		if (xioctl(fd, VIDIOC_QUERYBUF, &b) < 0) {
			printf("error=QUERYBUF: %s\n", strerror(errno));
			return 2;
		}
		mlen[i] = b.length;
		mem[i] = mmap(NULL, b.length, PROT_READ | PROT_WRITE, MAP_SHARED, fd, b.m.offset);
		if (mem[i] == MAP_FAILED || xioctl(fd, VIDIOC_QBUF, &b) < 0) {
			printf("error=buffer %u: %s\n", i, strerror(errno));
			return 2;
		}
	}

	struct fb fb = { .fd = -1 };
	if (fbdev) {
		if (fb_open(&fb, fbdev) < 0) {
			printf("error=framebuffer %s unusable\n", fbdev);
			return 2;
		}
		if (isatty(STDIN_FILENO) && ioctl(STDIN_FILENO, KDSETMODE, KD_GRAPHICS) == 0)
			tty_graphics = 1;
	}

	unsigned qw = pf->width / 2, qh = pf->height / 2;
	uint8_t *rgb = malloc((size_t)qw * qh * 3);
	if (!rgb)
		return 2;
	/* display LUT: black level 16 (of 255), gamma 1/2.2 */
	uint8_t lut[256];
	for (int i = 0; i < 256; i++) {
		double v = i <= 16 ? 0 : (i - 16) / 239.0;
		double g = 255 * pow(v, 1 / 2.2);
		lut[i] = (uint8_t)(g > 255 ? 255 : g);
	}
	int o[4]; /* positions of R, G1, G2, B in a quad: 0=(0,0) 1=(1,0) 2=(0,1) 3=(1,1) */
	for (int i = 0, g = 1; i < 4; i++) {
		char ch = bay->order[i];
		if (ch == 'R') o[0] = i; else if (ch == 'B') o[3] = i; else o[g++] = i;
	}

	int type = V4L2_BUF_TYPE_VIDEO_CAPTURE;
	if (xioctl(fd, VIDIOC_STREAMON, &type) < 0) {
		printf("error=STREAMON: %s\n", strerror(errno));
		console_text();
		return 2;
	}
	double t0 = now();
	int got = 0, timeouts = 0, errors = 0;
	/* why the capture ended: only "done" (frame count or duration reached) passes */
	const char *end = "stopped";
	double wr = 1, wb = 1, mean = 0;
	unsigned bars_range = 0;
	while (!stop) {
		if (seconds > 0 ? now() - t0 >= seconds : got >= nframes) {
			end = "done";
			break;
		}
		struct pollfd p = { .fd = fd, .events = POLLIN };
		int r = poll(&p, 1, 2000);
		if (r < 0 && errno == EINTR)
			continue;
		if (r <= 0) {
			if (++timeouts >= 3) {
				end = "timeout";
				break;
			}
			continue;
		}
		if (p.revents & (POLLERR | POLLHUP | POLLNVAL)) {
			end = "poll-error";
			break;
		}
		struct v4l2_buffer b = { .type = V4L2_BUF_TYPE_VIDEO_CAPTURE, .memory = V4L2_MEMORY_MMAP };
		if (xioctl(fd, VIDIOC_DQBUF, &b) < 0) {
			end = "dqbuf-error";
			break;
		}
		const uint8_t *img = mem[b.index];
		if ((b.flags & V4L2_BUF_FLAG_ERROR) ||
		    (b.bytesused && b.bytesused < (size_t)pf->bytesperline * pf->height)) {
			errors++;
			xioctl(fd, VIDIOC_QBUF, &b);
			continue;
		}
		got++;
		/* half-resolution RGB, channel sums for AE/AWB, column luma for the bars check */
		uint64_t sr = 0, sg = 0, sb = 0;
		unsigned col[8] = { 0 };
		for (unsigned y = 0; y < qh; y++) {
			const uint8_t *r0 = img + (size_t)(2 * y) * pf->bytesperline, *r1 = r0 + pf->bytesperline;
			uint8_t *dst = rgb + (size_t)y * qw * 3;
			for (unsigned x = 0; x < qw; x++) {
				unsigned v[4] = { get8(bay, r0, 2 * x), get8(bay, r0, 2 * x + 1),
						  get8(bay, r1, 2 * x), get8(bay, r1, 2 * x + 1) };
				unsigned R = v[o[0]], G = (v[o[1]] + v[o[2]]) / 2, B = v[o[3]];
				sr += R; sg += G; sb += B;
				if (y == qh / 2)
					col[x * 8 / qw] += (R * 77 + G * 150 + B * 29) >> 8;
				unsigned rr = (unsigned)(R * wr), bb = (unsigned)(B * wb);
				dst[3 * x] = lut[rr > 255 ? 255 : rr];
				dst[3 * x + 1] = lut[G];
				dst[3 * x + 2] = lut[bb > 255 ? 255 : bb];
			}
		}
		double n = (double)qw * qh;
		mean = (sr * 77 + sg * 150 + sb * 29) / 256.0 / n;
		unsigned cmin = 255, cmax = 0;
		for (int i = 0; i < 8; i++) {
			unsigned m = col[i] / (qw / 8);
			if (m < cmin) cmin = m;
			if (m > cmax) cmax = m;
		}
		bars_range = cmax - cmin;
		if (ae && tp < 0) {
			/* grey-world white balance, gain step towards a mean of ~90 */
			if (sr) wr = 0.7 * wr + 0.3 * ((double)sg / sr > 4 ? 4 : (double)sg / sr);
			if (sb) wb = 0.7 * wb + 0.3 * ((double)sg / sb > 4 ? 4 : (double)sg / sb);
			if (have_gain) {
				int step = (gmax - gmin) / 16 > gstep ? (gmax - gmin) / 16 : gstep;
				int ng = gain + (mean < 70 ? step : mean > 120 ? -step : 0);
				ng = ng < gmin ? gmin : ng > gmax ? gmax : ng;
				if (ng != gain && set_ctrl(cfd, V4L2_CID_ANALOGUE_GAIN, ng) == 0)
					gain = ng;
			}
		}
		if (fb.fd >= 0)
			fb_draw(&fb, rgb, qw, qh);
		xioctl(fd, VIDIOC_QBUF, &b);
	}
	double dt = now() - t0;
	xioctl(fd, VIDIOC_STREAMOFF, &type);
	if (tp > 0)
		set_ctrl(cfd, V4L2_CID_TEST_PATTERN, 0);
	console_text();

	printf("frames=%d timeouts=%d errors=%d end=%s fps=%.1f\n", got, timeouts, errors, end,
	       dt > 0 ? got / dt : 0);
	printf("mean=%.0f gain=%d wb=%.2f,%.2f\n", mean, gain, wr, wb);
	int ok = got > 0 && strcmp(end, "done") == 0;
	if (pattern) {
		int bars = bars_range > 100;
		printf("bars=%s range=%u\n", bars ? "ok" : "no", bars_range);
		ok = ok && bars;
	}
	if (ppm && got > 0) {
		FILE *f = fopen(ppm, "wb");
		if (f) {
			fprintf(f, "P6\n%u %u\n255\n", qw, qh);
			fwrite(rgb, 3, (size_t)qw * qh, f);
			fclose(f);
			printf("picture=%s %ux%u\n", ppm, qw, qh);
		}
	}
	for (unsigned i = 0; i < rb.count && i < NBUF; i++)
		munmap(mem[i], mlen[i]);
	close(fd);
	return ok ? 0 : 1;
}
