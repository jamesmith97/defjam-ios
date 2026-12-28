/*
 * pack_zip.h -- unpack a mod's ZIP: one folder at its root holds the pack, and loose files beside
 * it (a store's icon and readme) are left out. Plain C and zlib, tested off the device.
 */
#ifndef DEFJAM_PACK_ZIP_H
#define DEFJAM_PACK_ZIP_H

#include <stddef.h>
#include <stdint.h>

#define PACK_NAME 64

typedef enum {
    PACK_OK,
    PACK_NOT_A_ZIP,
    PACK_LAYOUT,                /* not one folder at the root, or a name the game cannot use */
    PACK_BAD,                   /* damaged, or something no pack needs: encryption, "..", 4 GB */
    PACK_WRITE,                 /* the destination could not be written: full, usually */
    PACK_CANCELLED
} PackResult;

/* Called as bytes are written. Return 0 to stop. */
typedef int (*PackProgress)(uint64_t done, uint64_t total, void *user);

/* The pack folder's name and the bytes in it, without unpacking. */
PackResult pack_measure(int fd, char name[PACK_NAME], uint64_t *bytes);
/* Unpack what is in that folder into dest, an existing empty folder. */
PackResult pack_extract(int fd, const char *dest, PackProgress progress, void *user);

#endif
