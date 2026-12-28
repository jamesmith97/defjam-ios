/* The mod helper run in this process, several times over: $1 is a bundle (python/ and helper/), $2 an empty data folder. */
#undef NDEBUG
#include <assert.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

#include "ios/ios_python.h"

static int finish(int started)
{
    int code = -1;
    assert(started);
    while (!ios_python_ended(&code))
        usleep(10000);
    return code;
}

int main(int argc, char **argv)
{
    char path[1024], line[512] = "", text[4096] = "";
    FILE *f;

    assert(argc > 2);
    setenv("DEFJAM_BUNDLE", argv[1], 1);
    assert(finish(ios_python_mods("status", argv[2], NULL, NULL)) == 0);
    snprintf(path, sizeof path, "%s/mod-manager/view.ini", argv[2]);
    assert((f = fopen(path, "r")) && fgets(line, sizeof line, f) && !strncmp(line, "[manager]", 9));
    fclose(f);
    /* A ZIP that is not there and a pack that is not installed are refused, and Python lives on. */
    assert(finish(ios_python_mods("install-local", argv[2], NULL, "/no/such.zip")) == 1);
    assert(finish(ios_python_mods("fighter-enable", argv[2], "nobody", NULL)) == 1);
    assert(finish(ios_python_mods("no-such-command", argv[2], NULL, NULL)) == 2);
    if (argc > 3) {                                     /* a clothing pack */
        assert(finish(ios_python_mods("install-local", argv[2], NULL, argv[3])) == 0);
        snprintf(path, sizeof path, "%s/mod-manager/state.json", argv[2]);
        assert((f = fopen(path, "r")) && fread(text, 1, sizeof text - 1, f) && strstr(text, "clothing"));
        fclose(f);
    }
    const char *script[] = { "/no/such.py", NULL };
    assert(finish(ios_python_start(script)) == 1);
    assert(finish(ios_python_mods("status", argv[2], NULL, NULL)) == 0);
    puts("mod helper in the process: all checks passed");
    return 0;
}
