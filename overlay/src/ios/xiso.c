/* xiso.c -- see xiso.h. */
#include "xiso.h"

#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

#define SECTOR 2048u
#define ATTR_DIRECTORY 0x10
#define MAX_DEPTH 16
#define MAX_DIR_BYTES (4u << 20)
#define MAX_FILES 20000u
#define CHUNK (1u << 20)

static const char k_magic[] = "MICROSOFT*XBOX*MEDIA";
/* A bare game partition, or one behind a video partition (xdvdfs.py lists which tools make which). */
static const uint64_t k_bases[] = { 0, 0xFD90, 0x30600, 0x0FD90000, 0x18300000 };

typedef struct {
    int fd;
    uint64_t base, size;        /* of the partition in the image, and the image */
    const char *dest;           /* NULL: only measure */
    uint64_t done, total;
    unsigned files;
    unsigned char *buffer;
    XisoProgress progress;
    void *user;
} Walk;

static uint32_t le32(const unsigned char *p)
{
    return p[0] | (uint32_t)p[1] << 8 | (uint32_t)p[2] << 16 | (uint32_t)p[3] << 24;
}

/* All of it, or 0. */
static int read_at(int fd, void *out, size_t n, uint64_t at)
{
    unsigned char *p = out;
    while (n) {
        ssize_t got = pread(fd, p, n, (off_t)at);
        if (got < 0 && errno == EINTR)
            continue;
        if (got <= 0)
            return 0;
        p += got;
        at += (uint64_t)got;
        n -= (size_t)got;
    }
    return 1;
}

static int write_all(int fd, const unsigned char *p, size_t n)
{
    while (n) {
        ssize_t put = write(fd, p, n);
        if (put < 0 && errno == EINTR)
            continue;
        if (put <= 0)
            return 0;
        p += put;
        n -= (size_t)put;
    }
    return 1;
}

static XisoResult open_image(int fd, Walk *w, uint32_t *root, uint32_t *root_size)
{
    unsigned char d[SECTOR];
    struct stat st;
    size_t i;

    if (fstat(fd, &st) != 0)
        return XISO_NOT_AN_IMAGE;
    w->size = (uint64_t)st.st_size;
    for (i = 0; i < sizeof k_bases / sizeof *k_bases; i++) {
        if (read_at(fd, d, sizeof d, k_bases[i] + 32 * SECTOR)
                && !memcmp(d, k_magic, sizeof k_magic - 1)) {
            w->base = k_bases[i];
            *root = le32(d + 0x14);
            *root_size = le32(d + 0x18);
            return XISO_OK;
        }
    }
    return XISO_NOT_AN_IMAGE;
}

/* A name from the image becomes part of a path: nothing that could leave the folder. */
static int safe_name(const char *name, size_t n)
{
    size_t i;
    if (!n || !strcmp(name, ".") || !strcmp(name, ".."))
        return 0;
    for (i = 0; i < n; i++)
        if ((unsigned char)name[i] < 0x20 || (unsigned char)name[i] > 0x7E
                || name[i] == '/' || name[i] == '\\' || name[i] == ':')
            return 0;
    return 1;
}

static XisoResult one_file(Walk *w, const char *path, uint32_t sector, uint32_t size)
{
    uint64_t at = w->base + (uint64_t)sector * SECTOR;
    uint32_t left = size;
    int out;

    if (++w->files > MAX_FILES)
        return XISO_BAD;
    if (size && at + size > w->size)
        return XISO_TRUNCATED;
    if (!w->dest) {
        w->total += size;
        return XISO_OK;
    }
    out = open(path, O_WRONLY | O_CREAT | O_TRUNC | O_NOFOLLOW, 0644);
    if (out < 0)
        return XISO_WRITE;
    while (left) {
        size_t n = left < CHUNK ? left : CHUNK;
        XisoResult bad = XISO_OK;
        if (!read_at(w->fd, w->buffer, n, at))
            bad = XISO_TRUNCATED;
        else if (!write_all(out, w->buffer, n))
            bad = XISO_WRITE;
        else {
            w->done += n;
            if (w->progress && !w->progress(w->done, w->total, w->user))
                bad = XISO_CANCELLED;
        }
        if (bad) {
            close(out);
            return bad;
        }
        at += n;
        left -= (uint32_t)n;
    }
    return close(out) == 0 ? XISO_OK : XISO_WRITE;
}

/* The entries of a directory form a tree but also lie one after another in each sector, so they
 * are read in order; a damaged tree link then loses nothing (xdvdfs.py). */
static XisoResult walk_dir(Walk *w, const char *path, uint32_t sector, uint32_t size, int depth)
{
    unsigned char *d;
    uint32_t base;
    XisoResult r = XISO_OK;

    if (!size)
        return XISO_OK;
    if (depth > MAX_DEPTH || size > MAX_DIR_BYTES)
        return XISO_BAD;
    if (!(d = malloc(size)))
        return XISO_BAD;
    if (!read_at(w->fd, d, size, w->base + (uint64_t)sector * SECTOR)) {
        free(d);
        return XISO_TRUNCATED;
    }
    for (base = 0; base < size && !r; base += SECTOR) {
        uint32_t end = size - base < SECTOR ? size - base : SECTOR, off = 0;
        while (off + 14 <= end && !r) {
            const unsigned char *e = d + base + off;
            unsigned n = e[13];
            char name[256], *child;
            size_t len;

            if (!n || le32(e) == 0xFFFFFFFFu || off + 14 + n > end)
                break;                          /* the padding after a sector's last entry */
            memcpy(name, e + 14, n);
            name[n] = 0;
            if (!safe_name(name, n)) {
                r = XISO_BAD;
                break;
            }
            len = strlen(path) + n + 2;
            if (!(child = malloc(len))) {
                r = XISO_BAD;
                break;
            }
            snprintf(child, len, "%s/%s", path, name);
            if (e[12] & ATTR_DIRECTORY) {
                if (w->dest && mkdir(child, 0755) != 0 && errno != EEXIST)
                    r = XISO_WRITE;
                else
                    r = walk_dir(w, child, le32(e + 4), le32(e + 8), depth + 1);
            } else {
                r = one_file(w, child, le32(e + 4), le32(e + 8));
            }
            free(child);
            off += (14 + n + 3) & ~3u;
        }
    }
    free(d);
    return r;
}

XisoResult xiso_measure(int fd, uint64_t *bytes, unsigned *files)
{
    Walk w = { .fd = fd };
    uint32_t root, size;
    XisoResult r = open_image(fd, &w, &root, &size);

    if (!r)
        r = walk_dir(&w, "", root, size, 0);
    *bytes = w.total;
    *files = w.files;
    return r;
}

XisoResult xiso_extract(int fd, const char *dest, XisoProgress progress, void *user)
{
    Walk w = { .fd = fd, .dest = dest, .progress = progress, .user = user };
    uint32_t root, size;
    unsigned files;
    XisoResult r = xiso_measure(fd, &w.total, &files);

    if (r)
        return r;
    if ((r = open_image(fd, &w, &root, &size)))
        return r;
    if (!(w.buffer = malloc(CHUNK)))
        return XISO_WRITE;
    r = walk_dir(&w, dest, root, size, 0);
    free(w.buffer);
    return r;
}
