/*
 * ios_python.h -- run the game's mod helper (setup/mods.py) inside this process. On a computer the
 * game starts it as a program of its own, which iOS does not allow. The app carries Python itself:
 * python/ is its standard library, helper/ the helper as upstream has it.
 */
#ifndef DEFJAM_IOS_PYTHON_H
#define DEFJAM_IOS_PYTHON_H

#ifdef __cplusplus
extern "C" {
#endif

/* The folder of the app, or $DEFJAM_BUNDLE in tests. */
const char *ios_python_bundle(void);
/* Start a script with its arguments: argv[0] is the script, NULL ends the list. One at a time; 0
 * when one is still running or a thread could not be made. The strings are copied. */
int ios_python_start(const char *const *argv);
/* 1 once the script started last has ended, with its exit code; 0 while it runs. */
int ios_python_ended(int *code);
/* A command of the mod helper for the data folder `data` and the game in data/game, with the pack
 * `id` or the ZIP `archive` where the command wants one. Otherwise as ios_python_start. */
int ios_python_mods(const char *command, const char *data, const char *id, const char *archive);

#ifdef __cplusplus
}
#endif

#endif
