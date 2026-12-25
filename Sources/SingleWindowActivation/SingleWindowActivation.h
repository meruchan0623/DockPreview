#pragma once
#include <ApplicationServices/ApplicationServices.h>

// Process Manager exposes the single-front-window activation option to C.
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
static inline bool ActivateFrontWindowOnly(pid_t pid) {
    ProcessSerialNumber process;
    return GetProcessForPID(pid, &process) == noErr &&
        SetFrontProcessWithOptions(&process, kSetFrontProcessFrontWindowOnly |
                                            kSetFrontProcessCausedByUser) == noErr;
}
#pragma clang diagnostic pop
