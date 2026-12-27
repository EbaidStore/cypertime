/* Game freeze for PS4 and PS5: "no time = no play" even when no game-side plugin is running.
   The running game process is stopped (SIGSTOP) and resumed (SIGCONT) when the shop opens time,
   so the game keeps its exact state and continues from the same frame. Only processes the system
   reports as an application with a game title id are touched, never system processes (NPXS...).
   Hardware validation is still required per firmware. */
#include "freeze.h"
#if defined(CYBERTIME_PS4) || defined(CYBERTIME_PS5)
#include <sys/types.h>
#include <sys/sysctl.h>
#include <sys/user.h>
#include <signal.h>
#include <stdlib.h>
#include <string.h>
#include <stdint.h>

#ifdef CYBERTIME_PS5
typedef struct app_info {
    uint32_t app_id;
    uint64_t unknown1;
    uint32_t app_type;
    char title_id[10];
    char unknown2[0x3c];
} app_info_t;
#else
typedef struct app_info {   /* PS4 layout (ps4-payload-sdk samples/ps) */
    uint32_t app_id;
    uint64_t unknown1;
    char title_id[14];
    char unknown2[0x3c];
} app_info_t;
#endif
int sceKernelGetAppInfo(pid_t pid, app_info_t *info);

/* Four upper-case letters + five digits (CUSA12345, PPSA01234, PLJM...), never NPXS system apps. */
static int is_game_title(const char *t) {
    for (int i = 0; i < 4; i++) if (t[i] < 'A' || t[i] > 'Z') return 0;
    for (int i = 4; i < 9; i++) if (t[i] < '0' || t[i] > '9') return 0;
    return strncmp(t, "NPX", 3) != 0;
}

int ct_games_list(CtGame *out, int max) {
    int mib[4] = {CTL_KERN, KERN_PROC, KERN_PROC_PROC, 0};
    size_t size = 0;
    if (sysctl(mib, 4, NULL, &size, NULL, 0) || !size) return -1;
    size += size / 4;
    char *buf = malloc(size);
    if (!buf) return -1;
    if (sysctl(mib, 4, buf, &size, NULL, 0)) { free(buf); return -1; }
    int found = 0;
    for (char *p = buf; p < buf + size;) {
        struct kinfo_proc *ki = (struct kinfo_proc *)p;
        if (ki->ki_structsize <= 0) break;
        p += ki->ki_structsize;
        app_info_t info;
        memset(&info, 0, sizeof info);
        if (sceKernelGetAppInfo(ki->ki_pid, &info) || !info.app_id) continue;
        char title[16];
        memset(title, 0, sizeof title);
        memcpy(title, info.title_id, sizeof info.title_id < 15 ? sizeof info.title_id : 15);
        if (!is_game_title(title)) continue;
        if (found < max) {
            out[found].pid = ki->ki_pid;
            out[found].stopped = ki->ki_stat == SSTOP;
            memcpy(out[found].title, title, 10); out[found].title[9] = 0;
        }
        found++;
    }
    free(buf);
    return found < max ? found : max;
}

int ct_game_signal(int pid, int stop) { return kill(pid, stop ? SIGSTOP : SIGCONT) == 0; }

int ct_freeze_apply(int freeze, int *games) {
    CtGame list[CT_GAMES_MAX];
    int n = ct_games_list(list, CT_GAMES_MAX), ok = 1;
    if (games) *games = n < 0 ? 0 : n;
    if (n < 0) return 0;
    for (int i = 0; i < n; i++) {
        if (freeze && !list[i].stopped && !ct_game_signal(list[i].pid, 1)) ok = 0;
        if (!freeze && list[i].stopped && !ct_game_signal(list[i].pid, 0)) ok = 0;
    }
    return ok;
}
#else
/* Linux lab build: an optional fake game list for tests ("<pid> <title>" lines in CT_FAKE_GAMES). */
#define _POSIX_C_SOURCE 200809L
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <signal.h>
#include <sys/types.h>
int ct_games_list(CtGame *out, int max) {
    const char *path = getenv("CT_FAKE_GAMES");
    if (!path) return 0;
    FILE *f = fopen(path, "r");
    if (!f) return 0;
    int n = 0, pid; char title[16];
    while (n < max && fscanf(f, "%d %15s", &pid, title) == 2) {
        out[n].pid = pid; out[n].stopped = 0;
        char stat[64]; snprintf(stat, sizeof stat, "/proc/%d/stat", pid);
        FILE *s = fopen(stat, "r");
        if (s) { int p; char comm[64], st = 0; if (fscanf(s, "%d %63s %c", &p, comm, &st) == 3) out[n].stopped = st == 'T'; fclose(s); }
        snprintf(out[n].title, sizeof out[n].title, "%s", title);
        n++;
    }
    fclose(f);
    return n;
}
int ct_game_signal(int pid, int stop) { return kill(pid, stop ? SIGSTOP : SIGCONT) == 0; }
int ct_freeze_apply(int freeze, int *games) {
    CtGame list[CT_GAMES_MAX];
    int n = ct_games_list(list, CT_GAMES_MAX), ok = 1;
    if (games) *games = n;
    for (int i = 0; i < n; i++) {
        if (freeze && !list[i].stopped && !ct_game_signal(list[i].pid, 1)) ok = 0;
        if (!freeze && list[i].stopped && !ct_game_signal(list[i].pid, 0)) ok = 0;
    }
    return ok;
}
#endif
