/* Checks of the plain C parts of the iOS port: cc -Isrc tests/ios/test_ios.c src/ios/touch_layout.c src/ios/xiso.c src/ios/pack_zip.c -lm -lz */
#undef NDEBUG
#include <assert.h>
#include <fcntl.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

#include <zlib.h>

#include "ios/pack_zip.h"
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
    /* Where the player put a control it is pressed, and nothing is left where it was. */
    touch_clear(&p);
    float was_x = p.control[TOUCH_L3].x, was_y = p.control[TOUCH_L3].y;
    touch_place(&p, TOUCH_L3, 852, 393, 0.5f, 0.4f, 1.5f);
    c = &p.control[TOUCH_L3];
    assert(c->x == 426 && touch_hit(&p, 426, 0.4f * 393) == TOUCH_L3 && touch_hit(&p, was_x, was_y) != TOUCH_L3);
    touch_place(&p, TOUCH_L3, 852, 393, 1.0f, 0.0f, 9.0f);  /* held to the screen and the largest size */
    assert(c->x + c->rx <= 852.01f && c->y - c->ry >= -0.01f && c->rx < 852 / 4);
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

/* ── A mod's ZIP ── */

static uint8_t s_zip[1 << 20], s_dir[4096];
static size_t s_zip_size, s_dir_size;
static unsigned s_zip_count;

static uint8_t *put(uint8_t *p, uint32_t v, int n) { while (n--) { *p++ = (uint8_t)v; v >>= 8; } return p; }

static void zip_add(const char *name, const void *data, size_t size, int packed)
{
    uint8_t *local = s_zip + s_zip_size, *p = local, *d = s_dir + s_dir_size;
    size_t n = strlen(name), out = size;
    uint32_t crc = (uint32_t)crc32(0, data, (uInt)size);
    uint8_t *body = local + 30 + n;

    if (packed) {
        z_stream s = { 0 };
        assert(deflateInit2(&s, 9, Z_DEFLATED, -15, 8, Z_DEFAULT_STRATEGY) == Z_OK);
        s.next_in = (Bytef *)(uintptr_t)data; s.avail_in = (uInt)size;
        s.next_out = body; s.avail_out = (uInt)(s_zip + sizeof s_zip - body);
        assert(deflate(&s, Z_FINISH) == Z_STREAM_END);
        out = s.total_out;
        deflateEnd(&s);
    } else if (size)
        memcpy(body, data, size);
    p = put(put(put(p, 0x04034b50, 4), 20, 2), 0, 2);
    p = put(put(put(p, packed ? 8 : 0, 2), 0, 4), crc, 4);
    p = put(put(put(put(p, (uint32_t)out, 4), (uint32_t)size, 4), (uint32_t)n, 2), 0, 2);
    memcpy(p, name, n);
    d = put(put(put(put(d, 0x02014b50, 4), 20, 2), 20, 2), 0, 2);
    d = put(put(put(d, packed ? 8 : 0, 2), 0, 4), crc, 4);
    d = put(put(put(d, (uint32_t)out, 4), (uint32_t)size, 4), (uint32_t)n, 2);
    d = put(put(put(put(put(d, 0, 4), 0, 2), 0, 2), 0, 4), (uint32_t)s_zip_size, 4);
    memcpy(d, name, n);
    s_dir_size += 46 + n;
    s_zip_size += 30 + n + out;
    s_zip_count++;
}

/* Close the ZIP into a file, and begin the next one. */
static int zip_file(const char *path)
{
    uint8_t end[22], *p = put(put(end, 0x06054b50, 4), 0, 4);
    int fd = open(path, O_RDWR | O_CREAT | O_TRUNC, 0644);

    put(put(put(put(put(p, s_zip_count, 2), s_zip_count, 2), (uint32_t)s_dir_size, 4), (uint32_t)s_zip_size, 4), 0, 2);
    assert(fd >= 0 && write(fd, s_zip, s_zip_size) == (ssize_t)s_zip_size && write(fd, s_dir, s_dir_size) == (ssize_t)s_dir_size
           && write(fd, end, sizeof end) == (ssize_t)sizeof end);
    s_zip_size = s_dir_size = s_zip_count = 0;
    return fd;
}

static void test_pack(const char *dir)
{
    static const char *const refused[] = { "p/../../x", "/p/x", "p//x", "p/./x", "p\\x" };
    char file[600], out[600], path[700], name[PACK_NAME];
    size_t big = 700000, got;
    uint8_t *data = malloc(big), *back = malloc(big + 1);
    uint64_t bytes;
    struct stat st;
    FILE *f;
    int fd, k = 0;

    for (size_t i = 0; i < big; i++)
        data[i] = (uint8_t)(i / 700 + (i * i) % 7);
    snprintf(file, sizeof file, "%s/mod.zip", dir);

    zip_add("icon.png", "i", 1, 0);
    zip_add("pack-1/", "", 0, 0);
    zip_add("pack-1/manifest.ini", "[pack]", 6, 0);
    zip_add("pack-1/hd/big.png", data, big, 1);
    zip_add("pack-1/empty.txt", "", 0, 1);
    fd = zip_file(file);
    assert(pack_measure(fd, name, &bytes) == PACK_OK && !strcmp(name, "pack-1") && bytes == big + 6);
    snprintf(out, sizeof out, "%s/pack", dir);
    assert(!mkdir(out, 0755) && pack_extract(fd, out, NULL, NULL) == PACK_OK);
    snprintf(path, sizeof path, "%s/hd/big.png", out);
    assert((f = fopen(path, "rb")) != NULL);
    got = fread(back, 1, big + 1, f);
    fclose(f);
    assert(got == big && !memcmp(back, data, big));
    snprintf(path, sizeof path, "%s/empty.txt", out);
    assert(!stat(path, &st) && st.st_size == 0);
    snprintf(path, sizeof path, "%s/icon.png", out);
    assert(stat(path, &st));
    assert(pack_extract(fd, out, NULL, NULL) == PACK_BAD);         /* the files are there already */
    snprintf(out, sizeof out, "%s/pack-stopped", dir);
    assert(!mkdir(out, 0755) && pack_extract(fd, out, stop_at_once, NULL) == PACK_CANCELLED);
    /* One wrong byte in the big picture. */
    assert(pread(fd, back, 1, 900) == 1);
    back[0] ^= 0x55;
    assert(pwrite(fd, back, 1, 900) == 1);
    snprintf(out, sizeof out, "%s/pack-damaged", dir);
    assert(!mkdir(out, 0755) && pack_extract(fd, out, NULL, NULL) == PACK_BAD);
    assert(!ftruncate(fd, 5000) && pack_measure(fd, name, &bytes) == PACK_NOT_A_ZIP);
    close(fd);

    for (size_t i = 0; i < sizeof refused / sizeof *refused; i++) {
        zip_add("p/ok", "x", 1, 0);
        zip_add(refused[i], "x", 1, 0);
        fd = zip_file(file);
        assert(pack_measure(fd, name, &bytes) == PACK_BAD);
        close(fd);
        k++;
    }
    zip_add("one/a", "x", 1, 0); zip_add("two/a", "x", 1, 0);
    fd = zip_file(file);
    assert(pack_measure(fd, name, &bytes) == PACK_LAYOUT);
    close(fd);
    zip_add("a;b/a", "x", 1, 0);
    fd = zip_file(file);
    assert(pack_measure(fd, name, &bytes) == PACK_LAYOUT && k == 5);
    close(fd);
    free(data);
    free(back);
}

int main(int argc, char **argv)
{
    test_layout();
    test_fingers();
    assert(argc > 1);
    test_xiso(argv[1]);
    test_pack(argv[1]);
    puts("ios C parts: all checks passed");
    return 0;
}
