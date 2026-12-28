#ifndef CT_RC5_POLICY_H
#define CT_RC5_POLICY_H
#include <stdint.h>
/* A completed CPU submission already received the panel. A missed/timed-out
 * event is NOT permission to write to the displayed GPU buffer. */
static inline int ct_rc5_event_draw(int event_ok,int64_t cpu,int64_t now) {
    return event_ok && !(cpu>0 && now>=cpu && now-cpu<100);
}
/* A cloud unlock is only valid for a short absolute lease. A wrong console
 * clock fails closed; locked commands are always accepted. */
static inline int ct_rc5_lease_locked(int locked,int64_t until,int64_t utc) {
    return locked || utc<=0 || until<=utc || until-utc>30;
}
#endif
