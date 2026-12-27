#ifndef CT_GATE_H
#define CT_GATE_H
#include <stdint.h>
#include <stddef.h>
#define CT_GATE_PATH 1024
#define CT_GATE_BOOT 65
typedef struct {
    char boot[CT_GATE_BOOT];
    uint64_t revision;
    int allow;
    int64_t until_ms;
} CtGate;
typedef struct {
    char boot[CT_GATE_BOOT];
    uint64_t revision;
    int applied_allow;
    int64_t observed_ms;
    uint64_t ticks;
} CtGateAck;
int64_t ct_gate_now(void);
int ct_gate_paths(const char *config,char *state,size_t state_size,char *ack,size_t ack_size);
int ct_gate_write(const char *path,const CtGate *g);
int ct_gate_read(const char *path,CtGate *g);
int ct_gate_ack_write(const char *path,const CtGateAck *a);
int ct_gate_ack_read(const char *path,CtGateAck *a);
int ct_gate_allowed(const CtGate *g,int64_t now);
int ct_gate_ack_matches(const CtGate *g,const CtGateAck *a,int64_t now);
#endif
