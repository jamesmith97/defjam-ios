/* Downloads every mod of mod_list.h as the launcher does and checks it: size, SHA-256, layout.
 * cc -Ioverlay/src tests/mods_online.c overlay/src/ios/pack_zip.c -lz; argument: an empty folder. */
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

#include "ios/mod_list.h"
#include "ios/pack_zip.h"

int main(int argc, char **argv)
{
    int failed = 0;
    if (argc < 2 || chdir(argv[1]))
        return 2;
    for (size_t i = 0; i < MOD_COUNT; i++) {
        const ModDownload *m = &k_mods[i];
        char cmd[1024], name[PACK_NAME] = "", manifest[128];
        uint64_t bytes = 0;
        struct stat st = { 0 };
        snprintf(cmd, sizeof cmd, "curl -sSfL --retry 3 -o mod.zip '%s' && echo '%s  mod.zip' | sha256sum -c --quiet", m->url, m->sha256);
        int got = system(cmd), fd = open("mod.zip", O_RDONLY);
        int r = fd < 0 ? -1 : (int)pack_measure(fd, name, &bytes);
        if (fd >= 0) fstat(fd, &st);
        mkdir(m->folder, 0755);
        if (!r) r = (int)pack_extract(fd, m->folder, NULL, NULL);
        snprintf(manifest, sizeof manifest, "%s/%s", m->folder, m->helper ? "fighters.json" : "manifest.ini");
        int ok = !got && !r && !strcmp(name, m->folder) && (unsigned long long)st.st_size == m->size && !access(manifest, R_OK);
        printf("%s: %s, folder %s, %llu bytes unpacked\n", m->name, ok ? "ok" : "FAILED", name, (unsigned long long)bytes);
        failed |= !ok;
        if (fd >= 0) close(fd);
        unlink("mod.zip");
        snprintf(cmd, sizeof cmd, "rm -rf './%s'", m->folder);
        if (system(cmd)) failed = 1;
    }
    return failed;
}
