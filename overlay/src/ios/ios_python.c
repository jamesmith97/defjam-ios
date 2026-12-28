/* ios_python.c -- see ios_python.h. */
#define PY_SSIZE_T_CLEAN
#include <Python.h>

#include "ios_python.h"

#include <pthread.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#ifdef __APPLE__
#include <mach-o/dyld.h>
#endif

#define ARGUMENTS 40
#define PATH_SIZE 2048

static char *s_argv[ARGUMENTS + 1];
static atomic_int s_running;
static atomic_int s_code;
static int s_python;            /* only the script's thread touches it */

/* sys.argv is set before. The helper's modules stay loaded: a second command starts faster. */
static const char k_run[] =
    "import os, runpy, sys, traceback\n"
    "code = 0\n"
    "try:\n"
    "    runpy.run_path(sys.argv[0], run_name='__main__')\n"
    "except SystemExit as end:\n"
    "    code = end.code if isinstance(end.code, int) else 0 if end.code is None else 1\n"
    "except BaseException:\n"
    "    traceback.print_exc()\n"
    "    code = 1\n"
    "sys.stdout.flush()\n";

const char *ios_python_bundle(void)
{
    static char path[PATH_SIZE];
    const char *test = getenv("DEFJAM_BUNDLE");
    if (test)
        return test;
#ifdef __APPLE__
    uint32_t size = sizeof path;
    if (!path[0] && !_NSGetExecutablePath(path, &size)) {
        char *slash = strrchr(path, '/');
        if (slash) *slash = 0;
    }
#endif
    return path;
}

static int start_python(void)
{
    PyConfig c;
    PyStatus s;
    char home[PATH_SIZE + 16];

    PyConfig_InitIsolatedConfig(&c);
    c.install_signal_handlers = 0;          /* the game has its own */
    c.write_bytecode = 0;                   /* the app's folder is read-only */
    c.buffered_stdio = 0;
    snprintf(home, sizeof home, "%s/python", ios_python_bundle());
    s = PyConfig_SetBytesString(&c, &c.home, home);
    if (!PyStatus_Exception(s))
        s = Py_InitializeFromConfig(&c);
    PyConfig_Clear(&c);
    if (PyStatus_Exception(s)) {
        fprintf(stderr, "[PYTHON] not started: %s\n", s.err_msg ? s.err_msg : "?");
        return 0;
    }
    PyEval_SaveThread();
    return 1;
}

static int run_script(void)
{
    int code = 1;
    PyGILState_STATE gil = PyGILState_Ensure();
    PyObject *list = PyList_New(0), *names = PyDict_New(), *done = NULL, *value;

    if (list && names) {
        for (char **a = s_argv; *a; a++) {
            PyObject *text = PyUnicode_DecodeFSDefault(*a);
            if (!text || PyList_Append(list, text)) PyErr_Clear();
            Py_XDECREF(text);
        }
        if (!PySys_SetObject("argv", list) && !PyDict_SetItemString(names, "__builtins__", PyEval_GetBuiltins()))
            done = PyRun_String(k_run, Py_file_input, names, names);
        if (done && (value = PyDict_GetItemString(names, "code")))
            code = (int)PyLong_AsLong(value);
    }
    if (PyErr_Occurred())
        PyErr_Print();
    Py_XDECREF(done);
    Py_XDECREF(names);
    Py_XDECREF(list);
    PyGILState_Release(gil);
    return code;
}

static void *thread_main(void *unused)
{
    (void)unused;
    if (!s_python)
        s_python = start_python();
    atomic_store(&s_code, s_python ? run_script() : 1);
    for (char **a = s_argv; *a; a++) {
        free(*a);
        *a = NULL;
    }
    atomic_store(&s_running, 0);
    return NULL;
}

int ios_python_start(const char *const *argv)
{
    pthread_attr_t attr;
    pthread_t thread;
    int n = 0, idle = 0, failed;

    if (!atomic_compare_exchange_strong(&s_running, &idle, 1))
        return 0;
    for (; argv[n] && n < ARGUMENTS; n++)
        s_argv[n] = strdup(argv[n]);
    s_argv[n] = NULL;
    pthread_attr_init(&attr);
    pthread_attr_setdetachstate(&attr, PTHREAD_CREATE_DETACHED);
    pthread_attr_setstacksize(&attr, 8u << 20);         /* a computer's main thread; 512 KB is iOS's */
    failed = argv[n] != NULL || pthread_create(&thread, &attr, thread_main, NULL);
    pthread_attr_destroy(&attr);
    if (failed) {
        while (n--) {
            free(s_argv[n]);
            s_argv[n] = NULL;
        }
        atomic_store(&s_running, 0);
    }
    return !failed;
}

int ios_python_ended(int *code)
{
    if (atomic_load(&s_running))
        return 0;
    *code = atomic_load(&s_code);
    return 1;
}

int ios_python_mods(const char *command, const char *data, const char *id, const char *archive)
{
    char script[PATH_SIZE + 32], game[PATH_SIZE], cancel[PATH_SIZE];
    const char *argv[ARGUMENTS + 1];
    static const char *const can[] = { "wide-v1", "language-v1", "story-caf-v1", "fighters-v1", "clothing-v1" };
    int n = 0;

    snprintf(script, sizeof script, "%s/helper/setup/mods.py", ios_python_bundle());
    snprintf(game, sizeof game, "%s/game", data);
    snprintf(cancel, sizeof cancel, "%s/mod-manager/cancel", data);
    unlink(cancel);                         /* left by a player who stopped the last one */
    argv[n++] = script; argv[n++] = command;
    argv[n++] = "--data-dir"; argv[n++] = data;
    argv[n++] = "--runtime"; argv[n++] = DEFJAM_VERSION;
    argv[n++] = "--cancel-file"; argv[n++] = cancel;
    argv[n++] = "--game-dir"; argv[n++] = game;
    for (size_t i = 0; i < sizeof can / sizeof *can; i++) {
        argv[n++] = "--capability"; argv[n++] = can[i];
    }
    if (id) { argv[n++] = "--id"; argv[n++] = id; }
    if (archive) { argv[n++] = "--archive"; argv[n++] = archive; }
    argv[n] = NULL;
    return ios_python_start(argv);
}
