#include "game_freeze.h"
#include <string.h>
int ct_game_init(CtGameFreeze *g,const char *config_path){
    memset(g,0,sizeof *g);g->last_ack_ms=-1;g->last_ack_allow=-1;
    return ct_gate_paths(config_path,g->state_path,sizeof g->state_path,g->ack_path,sizeof g->ack_path);
}
int ct_game_can_step(CtGameFreeze *g,int64_t now){
    g->valid=ct_gate_read(g->state_path,&g->snapshot);
    g->allowed=g->valid&&ct_gate_allowed(&g->snapshot,now);
    return g->allowed;
}
void ct_game_step_completed(CtGameFreeze *g){if(g->allowed)g->ticks++;}
int ct_game_feedback(CtGameFreeze *g,int64_t now){
    if(!g->valid||now<0)return 0;
    if(g->last_ack_revision==g->snapshot.revision&&g->last_ack_allow==g->allowed&&!strcmp(g->last_ack_boot,g->snapshot.boot)
        &&g->last_ack_ms>=0&&now-g->last_ack_ms<750)return 1;
    CtGateAck a={0};
    memcpy(a.boot,g->snapshot.boot,sizeof a.boot);a.revision=g->snapshot.revision;
    a.applied_allow=g->allowed;a.observed_ms=now;a.ticks=g->ticks;
    if(!ct_gate_ack_write(g->ack_path,&a))return 0;
    g->last_ack_ms=now;g->last_ack_revision=a.revision;g->last_ack_allow=a.applied_allow;memcpy(g->last_ack_boot,a.boot,sizeof g->last_ack_boot);
    return 1;
}
