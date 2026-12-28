/* Checks of the plain C parts of the iOS port: cc -Isrc tests/ios/test_ios.c src/ios/touch_layout.c src/ios/xiso.c -lm */
#undef NDEBUG
#include <assert.h>
#include <fcntl.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

#include "ios/touch_layout.h"
#include "ios/xiso.h"

static int overlap(const TouchControl *a, const TouchControl *b)
{
    float dx = fabsf(a->x - b->x), dy = fabsf(a->y - b->y);
    if (a->rx == a->ry && b->rx == b->ry)
        return dx * dx + dy * dy < (a->rx + b->rx) * (a->rx + b->rx);
    return dx < a->rx + b->rx && dy < a->ry + b->ry;
}

static void test_layout(void)
{
    /* iPhone SE, 15, 16 Pro Max, iPad mini, iPad Pro 13 */
    static const float s[][5] = { { 667, 375, 0, 0, 0 }, { 852, 393, 59, 59, 21 }, { 956, 440, 62, 62, 21 },
                                  { 1133, 744, 0, 0, 20 }, { 1376, 1032, 0, 0, 20 } };
    static const float sizes[] = { 0.8f, 1.0f, 1.06f };
    size_t i;
    int a, b, z;
    for (z = 0; z < 3; z++) for (i = 0; i < sizeof s / sizeof *s; i++) {
        TouchPad p;
        memset(&p, 0, sizeof p);
        touch_layout(&p, s[i][0], s[i][1], s[i][2], s[i][3], s[i][4], sizes[z]);
        for (a = 0; a < TOUCH_COUNT; a++) {
            const TouchControl *c = &p.control[a];
            if (c->x - c->rx < s[i][2] || c->x + c->rx > s[i][0] - s[i][3] || c->y - c->ry < 0 || c->y + c->ry > s[i][1]) {
                printf("screen %zu size %g: control %d off screen\n", i, sizes[z], a);
                abort();
            }
            assert(touch_hit(&p, c->x, c->y) == a);
            for (b = a + 1; b < TOUCH_COUNT; b++)
                if (overlap(c, &p.control[b])) {
                    printf("screen %zu size %g: controls %d and %d overlap\n", i, sizes[z], a, b);
                    abort();
                }
        }
    }
}

static void test_fingers(void)
{
    TouchPad p;
    TouchReport r;
    int f1, f2;
    const TouchControl *c;

    memset(&p, 0, sizeof p);
    touch_layout(&p, 852, 393, 59, 59, 21, 1);
    assert(touch_down(&p, &f1, 426, 200) == -1);            /* the middle is the game's */
    c = &p.control[TOUCH_LSTICK];
    assert(touch_down(&p, &f1, c->x, c->y) == TOUCH_LSTICK);
    touch_move(&p, &f1, c->x + 500, c->y);                  /* keeps its finger off the ring */
    c = &p.control[TOUCH_X];
    assert(touch_down(&p, &f2, c->x, c->y) == TOUCH_X);
    touch_report(&p, &r);
    assert(r.lx == 32767 && r.ly == 0 && r.analog[2] == 255 && r.analog[0] == 0);
    c = &p.control[TOUCH_A];
    touch_move(&p, &f2, c->x, c->y);                        /* slides from X to A */
    touch_report(&p, &r);
    assert(r.analog[2] == 0 && r.analog[0] == 255);
    touch_up(&p, &f1);
    touch_up(&p, &f2);
    touch_report(&p, &r);
    assert(!r.lx && !r.analog[0]);
    c = &p.control[TOUCH_LSTICK];
    touch_down(&p, &f1, c->x, c->y - 200 < 0 ? c->y - 30 : c->y - 30);
    touch_report(&p, &r);
    assert(r.ly > 0);                                       /* up is positive */
    touch_clear(&p);
    c = &p.control[TOUCH_DPAD];
    touch_down(&p, &f1, c->x - 25, c->y - 25);
    touch_report(&p, &r);
    assert(r.buttons == (1 | 4));                           /* up and left */
    touch_move(&p, &f1, c->x + 30, c->y + 3);
    touch_report(&p, &r);
    assert(r.buttons == 8);
}

/* A small image: default.xbe, and SOUND with one file longer than a copy chunk. */
static void put32(unsigned char *p, unsigned v) { p[0] = v; p[1] = v >> 8; p[2] = v >> 16; p[3] = v >> 24; }
static unsigned entry(unsigned char *p, const char *name, unsigned sector, unsigned size, int dir)
{
    memset(p, 0, 4);
    put32(p + 4, sector);
    put32(p + 8, size);
    p[12] = dir ? 0x10 : 0x80;
    p[13] = (unsigned char)strlen(name);
    memcpy(p + 14, name, strlen(name));
    return (14 + (unsigned)strlen(name) + 3) & ~3u;
}

static int stop_at_once(uint64_t d, uint64_t t, void *u) { (void)d; (void)t; (void)u; return 0; }

static void test_xiso(const char *dir)
{
    const unsigned big = 1500000, sectors = 40 + big / 2048 + 2;
    static const uint64_t bases[] = { 0, 0xFD90, 0x30600 };
    char path[512], out[512], cmd[600];
    size_t i;

    for (i = 0; i < 3; i++) {
        unsigned char *img = calloc(sectors, 2048), *back = malloc(big);
        unsigned n, files, k;
        uint64_t bytes;
        int fd;
        FILE *f;

        memcpy(img + 32 * 2048, "MICROSOFT*XBOX*MEDIA", 20);
        put32(img + 32 * 2048 + 0x14, 33);
        put32(img + 32 * 2048 + 0x18, 2048);
        memset(img + 33 * 2048, 0xFF, 2 * 2048);
        n = entry(img + 33 * 2048, "default.xbe", 35, 5, 0);
        n += entry(img + 33 * 2048 + n, "SOUND", 34, 2048, 1);
        entry(img + 33 * 2048 + n, "empty.txt", 0, 0, 0);
        entry(img + 34 * 2048, "Music.big", 36, big, 0);
        memcpy(img + 35 * 2048, "XBEH!", 5);
        for (k = 0; k < big; k++) img[36 * 2048 + k] = (unsigned char)(k * 7 + k / 251);

        snprintf(path, sizeof path, "%s/%zu.iso", dir, i);
        fd = open(path, O_RDWR | O_CREAT | O_TRUNC, 0644);
        assert(fd >= 0 && pwrite(fd, img, sectors * 2048u, (off_t)bases[i]) == (ssize_t)(sectors * 2048u));
        assert(xiso_measure(fd, &bytes, &files) == XISO_OK && files == 3 && bytes == big + 5);
        snprintf(out, sizeof out, "%s/out%zu", dir, i);
        mkdir(out, 0755);
        assert(xiso_extract(fd, out, stop_at_once, NULL) == XISO_CANCELLED);
        assert(xiso_extract(fd, out, NULL, NULL) == XISO_OK);
        snprintf(cmd, sizeof cmd, "%s/SOUND/Music.big", out);
        f = fopen(cmd, "rb");
        assert(f && fread(back, 1, big, f) == big && fgetc(f) == EOF && !memcmp(back, img + 36 * 2048, big));
        fclose(f);
        snprintf(cmd, sizeof cmd, "%s/empty.txt", out);
        assert(access(cmd, F_OK) == 0);

        /* Cut short, then a name that would leave the folder, then not an image at all. */
        assert(ftruncate(fd, (off_t)(bases[i] + 100 * 2048)) == 0 && xiso_measure(fd, &bytes, &files) == XISO_TRUNCATED);
        assert(pwrite(fd, img, sectors * 2048u, (off_t)bases[i]) > 0);
        memcpy(img + 34 * 2048 + 14, "../ic.big", 9);
        assert(pwrite(fd, img + 34 * 2048, 2048, (off_t)(bases[i] + 34 * 2048)) == 2048);
        assert(xiso_measure(fd, &bytes, &files) == XISO_BAD);
        assert(pwrite(fd, "x", 1, (off_t)(bases[i] + 32 * 2048)) == 1 && xiso_measure(fd, &bytes, &files) == XISO_NOT_AN_IMAGE);
        close(fd);
        free(img);
        free(back);
    }
}

int main(int argc, char **argv)
{
    test_layout();
    test_fingers();
    assert(argc > 1);
    test_xiso(argv[1]);
    puts("ios C parts: all checks passed");
    return 0;
}
