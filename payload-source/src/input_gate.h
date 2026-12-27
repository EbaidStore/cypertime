#ifndef CT_INPUT_GATE_H
#define CT_INPUT_GATE_H
#include "gate.h"
#include <stdint.h>
#define CT_INPUT_ARM_TEXT "CYBERTIME_INPUT_LAB_ENABLE_V1"
typedef struct {
    char gate_path[CT_GATE_PATH],ack_path[CT_GATE_PATH],arm_path[CT_GATE_PATH];
    CtGate grant;
    int valid,armed;
    int64_t next_poll,last_ack;
    uint64_t samples,last_revision;
    int last_allowed;
    char last_boot[CT_GATE_BOOT];
} CtInputGate;
int ct_input_paths(const char *config,char *arm,size_t arm_size,char *ack,size_t ack_size);
int ct_input_armed(const char *arm_path);
int ct_input_init(CtInputGate *p,const char *config);
/* Called by an active, owned game input adapter. 1 means input passes unchanged. */
int ct_input_allow(CtInputGate *p,int64_t now);
/* Only called after the adapter has processed a successful pad read. */
int ct_input_sample(CtInputGate *p,int allow,int64_t now);
/* ---- Controller counting (anti-cheat pricing) ----
   The game-side adapter notes every pad handle that returns connected data; the count of
   handles seen in the last CT_PADS_WINDOW_MS is published to <config>.input-pads. */
#define CT_PADS_MAX 8
#define CT_PADS_WINDOW_MS 3000
typedef struct { int32_t handle[CT_PADS_MAX]; int64_t seen[CT_PADS_MAX]; } CtPads;
void ct_pads_note(CtPads *p,int32_t handle,int connected,int64_t now);
int ct_pads_count(const CtPads *p,int64_t now);
int ct_pads_path(const char *config,char *out,size_t size);
int ct_pads_write(const char *path,int count,int64_t now);
/* Returns count, or -1 when the file is missing/stale (older than max_age_ms) or invalid. */
int ct_pads_read(const char *path,int64_t now,int64_t max_age_ms);
/* The PS4 payload arms the lock itself once paired, so every game is locked without time. */
int ct_input_arm_write(const char *arm_path);
#endif
