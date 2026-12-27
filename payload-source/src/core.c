#include "core.h"
#include <stdio.h>
#define MAX_MS (1440LL*60000)
const char *ct_state(const CtTimer *s){return s->state==CT_RUNNING?"running":s->state==CT_PAUSED?"paused":"idle";}
int64_t ct_remaining(const CtTimer *s,int64_t now){
    int64_t v=s->state==CT_RUNNING?s->end_ms-now:s->state==CT_PAUSED?s->remaining_ms:0;
    return v>0?v:0;
}
static void say(CtNotify note,const char *prefix,int minutes){
    char msg[256];snprintf(msg,sizeof msg,"%s: %d دقيقة",prefix,minutes);note(msg);
}
int ct_start(CtTimer *s,int64_t now,int minutes,int lease,CtNotify note){
    if(s->state!=CT_IDLE||s->pending_event||minutes<1||minutes>1440||lease<1||lease>86400)return 0;
    s->state=CT_RUNNING;s->end_ms=now+minutes*60000LL;s->lease_end_ms=now+lease*1000LL;s->last_warning=minutes>5?0:minutes>1?5:1;
    say(note,"سيبر تايم: بدأ الوقت",minutes);return 1;
}
int ct_extend(CtTimer *s,int64_t now,int minutes,CtNotify note){
    int64_t v=ct_remaining(s,now);
    if(s->state==CT_IDLE||minutes<1||minutes>1440||v+minutes*60000LL>MAX_MS)return 0;
    if(s->state==CT_RUNNING)s->end_ms+=minutes*60000LL;else s->remaining_ms+=minutes*60000LL;
    v+=minutes*60000LL;s->last_warning=v>300000?0:v>60000?5:1;
    say(note,"سيبر تايم: تم زيادة الوقت",minutes);return 1;
}
int ct_pause(CtTimer *s,int64_t now,CtNotify note){
    if(s->state!=CT_RUNNING)return 0;
    s->remaining_ms=ct_remaining(s,now);s->state=CT_PAUSED;note("سيبر تايم: الوقت متوقف مؤقتًا");return 1;
}
int ct_resume(CtTimer *s,int64_t now,CtNotify note){
    if(s->state!=CT_PAUSED)return 0;
    s->end_ms=now+s->remaining_ms;s->state=CT_RUNNING;note("سيبر تايم: الوقت رجع يشتغل");return 1;
}
int ct_lease(CtTimer *s,int64_t now,int seconds){
    if(seconds<1||seconds>86400)return 0;
    if(s->state!=CT_IDLE)s->lease_end_ms=now+seconds*1000LL;
    return 1;
}
void ct_stop(CtTimer *s,CtNotify note){
    if(s->state!=CT_IDLE)note("سيبر تايم: الوقت انتهى - توجّه إلى الكاشير");
    s->state=CT_IDLE;s->end_ms=s->remaining_ms=s->lease_end_ms=0;
}
void ct_tick(CtTimer *s,int64_t now,CtNotify note){
    if(s->state==CT_IDLE)return;
    if(s->state==CT_RUNNING&&ct_remaining(s,now)==0){
        s->pending_event="session_expired";s->state=CT_IDLE;note("سيبر تايم: انتهى الوقت - توجّه إلى الكاشير");return;
    }
    if(now>=s->lease_end_ms){
        s->pending_event="lease_lost";s->state=CT_IDLE;note("سيبر تايم: انقطع الاتصال بالكاشير - توجّه إلى الكاشير");return;
    }
    if(s->state==CT_RUNNING){
        int64_t v=ct_remaining(s,now);
        if(v<=60000&&s->last_warning!=1){s->last_warning=1;note("سيبر تايم: باقي دقيقة واحدة");}
        else if(v<=300000&&v>60000&&s->last_warning==0){s->last_warning=5;note("سيبر تايم: باقي 5 دقائق");}
    }
}
