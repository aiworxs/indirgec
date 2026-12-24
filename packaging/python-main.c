#include <Python.h>
#include <mach-o/dyld.h>
#include <limits.h>
#include <stdlib.h>
#include <string.h>
int main(int argc, char **argv) {
    char exe[PATH_MAX], home[PATH_MAX];
    uint32_t size = sizeof exe;
    if (_NSGetExecutablePath(exe,&size) || !realpath(exe,home)) return 120;
    for (int n=0; n<2; n++) {
        char *sep = strrchr(home,'/');
        if (!sep) return 120;
        *sep=0;
    }
    PyPreConfig pre;
    PyPreConfig_InitIsolatedConfig(&pre);
    pre.utf8_mode = 1;
    PyStatus init=Py_PreInitialize(&pre);
    if (PyStatus_Exception(init)) Py_ExitStatusException(init);
    PyConfig config;
    PyConfig_InitIsolatedConfig(&config);
    config.parse_argv=1;
    config.write_bytecode=0;
    PyStatus status=PyConfig_SetBytesString(&config,&config.home,home);
    if (!PyStatus_Exception(status)) status=PyConfig_SetBytesString(&config,&config.program_name,exe);
    if (!PyStatus_Exception(status)) status=PyConfig_SetBytesArgv(&config,argc,argv);
    if (!PyStatus_Exception(status)) status=Py_InitializeFromConfig(&config);
    PyConfig_Clear(&config);
    if (PyStatus_Exception(status)) Py_ExitStatusException(status);
    return Py_RunMain();
}
