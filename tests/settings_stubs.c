/* settings_stubs.c -- for the preview app: what the settings panel asks of the game, with made-up answers. */
#include <stdio.h>
#include <string.h>

#include "hooks/song_convert.h"
#include "hooks/song_library.h"
#include "patches/battle_cpu.h"
#include "patches/cheats.h"
#include "patches/song_cursor.h"

int cheats_story_info(CheatStory *out)
{
    CheatStory s = { 1, 12500, 340, { 1, 3, CHEAT_STYLE_NONE } };
    *out = s;
    return 1;
}
void cheats_story_request(int action, int m, int a, int b) { printf("story %d %d %d %d\n", action, m, a, b); }
const char *cheats_story_status(void) { return ""; }

int battle_cpu_profiles(BattleCpuProfiles *out)
{
    memset(out, 0, sizeof *out);
    strcpy(out->names[0], "TOTO");
    out->choice[1] = out->choice[2] = out->choice[3] = -1;
    return 1;
}
void battle_cpu_choose_profile(unsigned slot, int profile) { printf("cpu %u %d\n", slot, profile); }

int song_library_scan(const char *root, SongPool pool, SongEntry *out, int max, int *overflow)
{
    int n = pool == SONG_MENU ? 2 : pool == SONG_STAGE ? 1 : 0;
    (void)root; (void)max;
    if (overflow) *overflow = 0;
    memset(out, 0, (size_t)n * sizeof *out);
    for (int i = 0; i < n; i++) {
        snprintf(out[i].path, sizeof out[i].path, "/songs/Test song %d.mp3", i + 1);
        snprintf(out[i].id, sizeof out[i].id, "u0000000%d", i);
        out[i].on = 1;
    }
    return n;
}
int song_library_capacity(SongPool pool, int restored) { (void)pool; (void)restored; return 40; }
int song_library_save(const char *root, SongPool pool, const SongEntry *e, int n) { (void)root; (void)pool; (void)e; (void)n; return 1; }
void song_library_folder(const char *root, SongPool pool, char *out, size_t size) { (void)pool; snprintf(out, size, "%s/songs", root); }
const SongRetailCue *song_retail_cues(size_t *count)
{
    static const SongRetailCue c[] = { { "a", "Afterhours / Pop Off (default)" }, { "b", "Make It Hurt" } };
    *count = 2;
    return c;
}
int song_is_music_file(const char *path) { (void)path; return 1; }
int song_read_tags(const char *path, SongTags *out)
{
    snprintf(out->title, sizeof out->title, "%s", strrchr(path, '/') + 1);
    strcpy(out->artist, "Test artist");
    return 1;
}
void song_cursor_request(int what, const char *from) { printf("song %d %s\n", what, from); }
