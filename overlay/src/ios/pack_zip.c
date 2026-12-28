/* pack_zip.c -- see pack_zip.h. */
#include "pack_zip.h"

#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>
#include <zlib.h>

#define DIRECTORY_MAX (64u << 20)
#define CHUNK         (256u << 10)

typedef struct {
    char name[1024];
    unsigned method, flags;
    uint32_t crc, packed, size, at;
} Entry;

typedef struct {
    int fd;
    uint64_t length;
    uint8_t *dir;               /* the central directory */
    size_t dir_size, next;
    unsigned count, read;
} Zip;

static unsigned u16(const uint8_t *p) { return p[0] | (unsigned)p[1] << 8; }
static uint32_t u32(const uint8_t *p) { return u16(p) | (uint32_t)u16(p + 2) << 16; }

static int read_at(int fd, void *to, size_t n, uint64_t at)
{
    uint8_t *p = to;
    while (n) {
        ssize_t got = pread(fd, p, n, (off_t)at);
        if (got < 0 && errno == EINTR)
            continue;
        if (got <= 0)
            return 0;
        p += got; at += (uint64_t)got; n -= (size_t)got;
    }
    return 1;
}

static PackResult zip_open(Zip *z, int fd)
{
    uint8_t *tail;
    struct stat st;
    size_t n, i;

    memset(z, 0, sizeof *z);
    z->fd = fd;
    if (fstat(fd, &st) || st.st_size < 22)
        return PACK_NOT_A_ZIP;
    z->length = (uint64_t)st.st_size;
    n = z->length < 65557 ? (size_t)z->length : 65557;      /* the end record and its longest comment */
    if (!(tail = malloc(n)))
        return PACK_BAD;
    if (!read_at(fd, tail, n, z->length - n)) {
        free(tail);
        return PACK_BAD;
    }
    for (i = n - 22; u32(tail + i) != 0x06054b50; i--)
        if (!i) {
            free(tail);
            return PACK_NOT_A_ZIP;
        }
    uint32_t size = u32(tail + i + 12), at = u32(tail + i + 16);
    z->count = u16(tail + i + 10);
    free(tail);
    if (z->count == 0xffff || at == 0xffffffff || size > DIRECTORY_MAX || (uint64_t)at + size > z->length)
        return PACK_BAD;
    if (!(z->dir = malloc(size + 1u)))
        return PACK_BAD;
    z->dir_size = size;
    if (!read_at(fd, z->dir, size, at)) {
        free(z->dir);
        z->dir = NULL;
        return PACK_BAD;
    }
    return PACK_OK;
}

/* A path of plain names: nothing that leaves the folder it is put in. */
static int safe_path(const char *s, size_t n)
{
    size_t start = 0;
    if (!n || strlen(s) != n)
        return 0;
    for (size_t i = 0; i <= n; i++) {
        if (s[i] == '\\' || (i < n && (unsigned char)s[i] < 32))
            return 0;
        if (s[i] && s[i] != '/')
            continue;
        size_t part = i - start;
        if ((!part && i < n) || part > 255 || (part == 1 && s[start] == '.') || (part == 2 && s[start] == '.' && s[start + 1] == '.'))
            return 0;
        start = i + 1;
    }
    return 1;
}

/* 1 with the next entry, 0 at the end, -1 when it makes no sense. */
static int next_entry(Zip *z, Entry *e)
{
    const uint8_t *p = z->dir + z->next;
    size_t left = z->dir_size - z->next, name;

    if (z->read == z->count)
        return 0;
    if (left < 46 || u32(p) != 0x02014b50)
        return -1;
    name = u16(p + 28);
    if (left < 46 + name + u16(p + 30) + u16(p + 32) || name >= sizeof e->name)
        return -1;
    memcpy(e->name, p + 46, name);
    e->name[name] = 0;
    if (!safe_path(e->name, name))
        return -1;
    e->flags = u16(p + 8); e->method = u16(p + 10);
    e->crc = u32(p + 16); e->packed = u32(p + 20); e->size = u32(p + 24); e->at = u32(p + 42);
    if ((e->flags & 1) || (e->method != 0 && e->method != 8) || e->packed == 0xffffffff || e->size == 0xffffffff || e->at == 0xffffffff)
        return -1;
    z->next += 46 + name + u16(p + 30) + u16(p + 32);
    z->read++;
    return 1;
}

/* What follows "folder/" in an entry of the pack folder, or NULL for the rest. */
static const char *inside(const char *path)
{
    const char *slash = strchr(path, '/');
    return !slash || !strncmp(path, "__MACOSX/", 9) ? NULL : slash + 1;
}

/* The game separates pack names with ';' and takes them for folders. */
static int usable_name(const char *s, size_t n)
{
    if (!n || n >= PACK_NAME || s[0] == '.' || s[0] == ' ' || s[n - 1] == ' ')
        return 0;
    for (size_t i = 0; i < n; i++)
        if ((unsigned char)s[i] < 32 || (unsigned char)s[i] > 126 || strchr(";:\"'%", s[i]))
            return 0;
    return 1;
}

static PackResult measure(Zip *z, char name[PACK_NAME], uint64_t *bytes)
{
    Entry e;
    int more;

    name[0] = 0;
    *bytes = 0;
    while ((more = next_entry(z, &e)) > 0) {
        const char *rest = inside(e.name);
        size_t n = rest ? (size_t)(rest - e.name - 1) : 0;
        if (!rest)
            continue;
        if (!usable_name(e.name, n))
            return PACK_LAYOUT;
        if (!name[0]) {
            memcpy(name, e.name, n);
            name[n] = 0;
        } else if (strlen(name) != n || memcmp(name, e.name, n))
            return PACK_LAYOUT;
        *bytes += e.size;
    }
    return more < 0 ? PACK_BAD : name[0] ? PACK_OK : PACK_LAYOUT;
}

PackResult pack_measure(int fd, char name[PACK_NAME], uint64_t *bytes)
{
    Zip z;
    PackResult r = zip_open(&z, fd);
    if (!r)
        r = measure(&z, name, bytes);
    free(z.dir);
    return r;
}

/* Make the folders of path, which begins below the first `from` characters. */
static int make_folders(char *path, size_t from)
{
    for (char *p = path + from; (p = strchr(p, '/')); p++) {
        *p = 0;
        int failed = mkdir(path, 0755) && errno != EEXIST;
        *p = '/';
        if (failed)
            return 0;
    }
    return 1;
}

static int write_all(int fd, const uint8_t *p, size_t n)
{
    while (n) {
        ssize_t put = write(fd, p, n);
        if (put < 0 && errno == EINTR)
            continue;
        if (put <= 0)
            return 0;
        p += put; n -= (size_t)put;
    }
    return 1;
}

typedef struct { uint64_t done, total; PackProgress call; void *user; } Meter;

static PackResult copy_entry(const Zip *z, const Entry *e, int out, uint8_t *in, uint8_t *plain, Meter *m)
{
    uint8_t head[30];
    uint64_t at = e->at;
    uint32_t left = e->packed, written = 0;
    uLong crc = crc32(0, NULL, 0);
    z_stream s;
    int state = Z_OK;
    PackResult r = PACK_OK;

    if (!read_at(z->fd, head, sizeof head, at) || u32(head) != 0x04034b50)
        return PACK_BAD;
    at += 30 + u16(head + 26) + u16(head + 28);
    memset(&s, 0, sizeof s);
    if (e->method == 8 && inflateInit2(&s, -MAX_WBITS) != Z_OK)
        return PACK_BAD;
    while (!r && left && state != Z_STREAM_END) {
        uint32_t n = left < CHUNK ? left : CHUNK;
        if (!read_at(z->fd, in, n, at)) {
            r = PACK_BAD;
            break;
        }
        at += n; left -= n;
        s.next_in = in; s.avail_in = n;
        do {
            const uint8_t *from = in;
            uint32_t got = n;
            if (e->method == 8) {
                s.next_out = plain; s.avail_out = CHUNK;
                state = inflate(&s, Z_NO_FLUSH);
                if (state != Z_OK && state != Z_STREAM_END && state != Z_BUF_ERROR) {
                    r = PACK_BAD;
                    break;
                }
                from = plain;
                got = CHUNK - s.avail_out;
            }
            if (got > e->size - written) {
                r = PACK_BAD;
                break;
            }
            crc = crc32(crc, from, got);
            if (!write_all(out, from, got)) {
                r = PACK_WRITE;
                break;
            }
            written += got; m->done += got;
            if (m->call && !m->call(m->done, m->total, m->user))
                r = PACK_CANCELLED;
        } while (!r && e->method == 8 && state != Z_STREAM_END && (s.avail_in || !s.avail_out));
    }
    if (e->method == 8)
        inflateEnd(&s);
    if (!r && (written != e->size || crc != e->crc || (e->method == 8 && state != Z_STREAM_END)))
        r = PACK_BAD;
    return r;
}

PackResult pack_extract(int fd, const char *dest, PackProgress progress, void *user)
{
    Zip z;
    Entry e;
    Meter m = { 0, 0, progress, user };
    char name[PACK_NAME], path[2048];
    uint8_t *buffers = NULL;
    int more = 0;
    PackResult r = zip_open(&z, fd);

    if (!r)
        r = measure(&z, name, &m.total);
    if (!r && !(buffers = malloc(2 * CHUNK)))
        r = PACK_WRITE;
    z.next = 0; z.read = 0;
    while (!r && (more = next_entry(&z, &e)) > 0) {
        const char *rest = inside(e.name);
        if (!rest || !*rest)
            continue;
        int length = snprintf(path, sizeof path, "%s/%s", dest, rest);
        if (length < 0 || (size_t)length >= sizeof path) {
            r = PACK_BAD;
            break;
        }
        if (!make_folders(path, strlen(dest) + 1)) {
            r = PACK_WRITE;
            break;
        }
        if (path[length - 1] == '/')
            continue;
        int out = open(path, O_WRONLY | O_CREAT | O_EXCL, 0644);
        if (out < 0) {
            r = errno == EEXIST ? PACK_BAD : PACK_WRITE;
            break;
        }
        r = copy_entry(&z, &e, out, buffers, buffers + CHUNK, &m);
        if (close(out) && !r)
            r = PACK_WRITE;
    }
    if (!r && more < 0)
        r = PACK_BAD;
    free(buffers);
    free(z.dir);
    return r;
}
