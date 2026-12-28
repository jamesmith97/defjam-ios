/*
 * xiso.h -- unpack an Xbox disc image (XDVDFS) into a folder. Plain C, tested off the device.
 * The format follows the toolkit's tools/xiso/xdvdfs.py.
 */
#ifndef DEFJAM_XISO_H
#define DEFJAM_XISO_H

#include <stddef.h>
#include <stdint.h>

typedef enum {
    XISO_OK,
    XISO_NOT_AN_IMAGE,          /* no Xbox file system in it */
    XISO_TRUNCATED,             /* the image ends before a file does */
    XISO_BAD,                   /* the file system makes no sense */
    XISO_WRITE,                 /* the destination could not be written: full, usually */
    XISO_CANCELLED
} XisoResult;

/* Called as bytes are written. Return 0 to stop. */
typedef int (*XisoProgress)(uint64_t done, uint64_t total, void *user);

/* The bytes and files in the image, without unpacking. */
XisoResult xiso_measure(int fd, uint64_t *bytes, unsigned *files);
/* Unpack everything below dest, an existing folder. */
XisoResult xiso_extract(int fd, const char *dest, XisoProgress progress, void *user);

#endif
