/* A language pack's own letters in the text the fight draws byte by byte.
 *
 * The fight's bitmap fonts (befonts.viv) have two sets of routines: one reads a string as bytes and
 * one as 16-bit characters. The pause menu, the first-time help and other fight text turn their
 * strings into UTF-8 (USA guest 0x00045320) and then use the byte routines, which take every byte for
 * a character of its own. English survives that; a pack's letters (Thai, and U+E000 on) are three
 * bytes each, none of which is in the font, so nothing is drawn. A string with such a letter is handed
 * to the 16-bit twin of the same routine (same arguments); any other string goes on as before:
 *
 *   draw     0x001DC9A6 (font, x, y, text, last)               -> 0x001DCBC8
 *   measure  0x001DCDF0 (font, text, four pointers to edges)   -> 0x001DD027
 *
 * The wrappers are in src/recomp_manual.c.
 */
#include <stdint.h>
#include "recomp/gen/recomp_types.h"

#define LONGEST 1024u       /* the game's own buffers for these strings hold 0x400 bytes */

static int follows(uint32_t at)
{
    return (MEM8(at) & 0xC0) == 0x80;
}

/* The character at `at` and how many bytes it takes; a byte that is no UTF-8 stands for itself. */
static uint16_t character(uint32_t at, uint32_t *bytes)
{
    const uint32_t lead = MEM8(at);

    if ((lead & 0xF0) == 0xE0 && follows(at + 1) && follows(at + 2)) {
        *bytes = 3;
        return (uint16_t)((lead & 0x0F) << 12 | (MEM8(at + 1) & 0x3Fu) << 6 | (MEM8(at + 2) & 0x3Fu));
    }
    if ((lead & 0xE0) == 0xC0 && follows(at + 1)) {
        *bytes = 2;
        return (uint16_t)((lead & 0x1F) << 6 | (MEM8(at + 1) & 0x3Fu));
    }
    *bytes = 1;
    return (uint16_t)lead;
}

/* At a byte routine's entry: call its 16-bit twin with a copy of argument number `text`. 0: not needed. */
int defjam_pack_text(uint32_t text, uint32_t arguments, uint32_t returns_to, void (*twin)(void))
{
    const uint32_t entry = g_esp, from = MEM32(entry + 4 + 4 * text);
    uint32_t at, bytes, length = 0, wanted = 0, copy, i;

    if (!from)
        return 0;
    for (at = from; MEM8(at) && length < LONGEST; at += bytes, length++) {
        character(at, &bytes);
        wanted |= bytes == 3;
    }
    if (!wanted || length == LONGEST)
        return 0;

    copy = (entry - 2 * (length + 1)) & ~15u;       /* on the guest's stack, below the caller */
    for (at = from, i = 0; i < length; i++, at += bytes)
        MEM16(copy + 2 * i) = character(at, &bytes);
    MEM16(copy + 2 * length) = 0;

    g_esp = copy;
    for (i = arguments; i-- > 0;)
        PUSH32(g_esp, i == text ? copy : MEM32(entry + 4 + 4 * i));
    PUSH32(g_esp, returns_to);
    twin();
    g_esp = entry + 4;                              /* cdecl: the caller drops the arguments */
    return 1;
}
