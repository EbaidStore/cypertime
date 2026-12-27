#ifndef CT_CORE_H
#define CT_CORE_H
#include <stdint.h>
typedef enum { CT_IDLE, CT_RUNNING, CT_PAUSED } CtState;
typedef struct {
    CtState state;
    int64_t end_ms, remaining_ms, lease_end_ms;
    int last_warning;
    const char *pending_event;
} CtTimer;
typedef void (*CtNotify)(const char *);
const char *ct_state(const CtTimer *s);
int64_t ct_remaining(const CtTimer *s,int64_t now);
int ct_start(CtTimer *s,int64_t now,int minutes,int lease,CtNotify note);
int ct_extend(CtTimer *s,int64_t now,int minutes,CtNotify note);
int ct_pause(CtTimer *s,int64_t now,CtNotify note);
int ct_resume(CtTimer *s,int64_t now,CtNotify note);
int ct_lease(CtTimer *s,int64_t now,int seconds);
void ct_stop(CtTimer *s,CtNotify note);
void ct_tick(CtTimer *s,int64_t now,CtNotify note);
#endif
