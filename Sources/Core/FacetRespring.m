// SPDX-License-Identifier: GPL-3.0-only
//
//  FacetRespring.m
//

#import "FacetRespring.h"
#import <signal.h>
#import <errno.h>
#import <string.h>

extern int proc_listpids(uint32_t type, uint32_t typeInfo, void *buffer, int buffersize);
extern int proc_name(int pid, void *buffer, uint32_t buffersize);

#define FACET_PROC_ALL_PIDS 1

static pid_t FacetFindSpringBoardPID(void) {
    // Preferred: enumerate every PID and match the process name.
    int bytes = proc_listpids(FACET_PROC_ALL_PIDS, 0, NULL, 0);
    if (bytes > 0) {
        NSMutableData *storage = [NSMutableData dataWithLength:(NSUInteger)bytes];
        bytes = proc_listpids(FACET_PROC_ALL_PIDS, 0, storage.mutableBytes, bytes);
        if (bytes > 0) {
            const pid_t *pids = storage.bytes;
            size_t count = (size_t)bytes / sizeof(*pids);
            for (size_t i = 0; i < count; ++i) {
                if (pids[i] <= 1) continue;
                char name[64] = {0};
                if (proc_name(pids[i], name, sizeof(name)) > 0 &&
                    strcmp(name, "SpringBoard") == 0) {
                    return pids[i];
                }
            }
        }
    }
    // Fallback: a filtered process list can hide SpringBoard, but proc_name
    // still answers for a caller-supplied PID, so probe the low PID range.
    for (pid_t pid = 2; pid <= 4096; ++pid) {
        char name[64] = {0};
        if (proc_name(pid, name, sizeof(name)) > 0 &&
            strcmp(name, "SpringBoard") == 0) {
            return pid;
        }
    }
    return -1;
}

int FacetRespringViaKill(void) {
    pid_t pid = FacetFindSpringBoardPID();
    if (pid <= 1) return -1;
    if (kill(pid, SIGKILL) == 0) return 0;
    return errno ? errno : -1;
}
