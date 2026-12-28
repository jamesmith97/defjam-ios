/*
 * mod_list.h -- the mods the launcher offers. Each is downloaded on the phone from its author's page
 * and must be the very file named here, which is the record in github.com/vyanhursky/DefJamFFNY-mods.
 * In the game's order: where two packs replace the same picture, the later one is seen.
 */
#ifndef DEFJAM_MOD_LIST_H
#define DEFJAM_MOD_LIST_H

typedef struct {
    const char *folder;         /* the ZIP's own folder, and the pack's name to the game */
    const char *name, *thai, *english;
    const char *url, *sha256;
    unsigned long long size;
    int helper;                 /* a fighter: upstream's helper prepares it from the game files (ios_python.h) */
} ModDownload;

static const ModDownload k_mods[] = {
    { "hd-fighters-v1-1-0", "HD Fighters", "ตัวละครในไฟต์คมชัดขึ้น 69 ตัว", "Sharper textures for 69 fighters",
      "https://thunderstore.io/package/download/DefJamRecompiled/HD_Fighters/1.1.1/",
      "92178ecb813f135113c30c6e00d424b8df9a6d85894b3748575b7a4b081e11e6", 681806499, 0 },
    { "menu-ui-hd-wide-v1-7-1", "HD Menus and UI", "เมนู หลอดพลัง และฉากหลังเต็มจอกว้าง", "Menus, fight HUD and widescreen backgrounds",
      "https://thunderstore.io/package/download/DefJamRecompiled/HD_Menus_and_UI/1.7.3/",
      "d964924de355daa485ebfdc8cbc2871bad556d7dd55ba1b1e7860e99f15f3efe", 615973850, 0 },
    { "hd-fighter-portraits-v1-0-1", "HD Fighter Portraits", "รูปหน้าเลือกตัวละครและหน้าโหลด", "Fighter Select and loading portraits",
      "https://thunderstore.io/package/download/DefJamRecompiled/HD_Fighter_Portraits/1.0.3/",
      "4520b552bc42e439846bd4929dd5df085bc257137b470b51e0bfddb0d0431e05", 752372698, 0 },
    { "fighter-2pac-ffny-recomp", "2PAC", "ตัวละครใหม่ มี 3 ชุด พร้อมเสียงและท่าเปิดตัว", "A new fighter with 3 outfits, voice and entrance",
      "https://thunderstore.io/package/download/DefJamRecompiled/2PAC_Fighter_Restoration_Mod/1.7.1/",
      "720396bb6c056c3323fb1af280c5dc08a42f40547995ddb32541f7e60724688b", 96728280, 1 },
};
#define MOD_COUNT (sizeof k_mods / sizeof *k_mods)

#endif
