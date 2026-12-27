#include "core.h"
#include <assert.h>
#include <stdio.h>
#include <string.h>
static int count;
static void note(const char *str){assert(str&&*str);count++;}
int main(void){
    CtTimer t={0};assert(!ct_start(&t,0,0,5,note));assert(ct_start(&t,1000,10,900,note));
    assert(ct_remaining(&t,1000)==600000);assert(!ct_start(&t,1000,1,900,note));
    assert(ct_pause(&t,61000,note));assert(ct_remaining(&t,121000)==540000);
    assert(ct_extend(&t,121000,1,note));assert(ct_remaining(&t,121000)==600000);
    assert(ct_resume(&t,121000,note));assert(ct_remaining(&t,421000)==300000);
    int n=count;ct_tick(&t,421000,note);assert(count==n+1);ct_tick(&t,421100,note);assert(count==n+1);
    ct_tick(&t,661000,note);assert(count==n+2);
    ct_tick(&t,721000,note);assert(t.state==CT_IDLE&&!strcmp(t.pending_event,"session_expired"));
    assert(!ct_start(&t,721000,1,5,note));t.pending_event=NULL;
    assert(ct_start(&t,800000,5,2,note));assert(ct_pause(&t,801000,note));
    ct_tick(&t,802000,note);assert(t.state==CT_IDLE&&!strcmp(t.pending_event,"lease_lost"));
    t.pending_event=NULL;assert(ct_start(&t,900000,2,5,note));assert(ct_lease(&t,904000,10));
    ct_tick(&t,909000,note);assert(t.state==CT_RUNNING);ct_stop(&t,note);assert(t.state==CT_IDLE);
    puts("PASS core: duration / pause / extension / resume / warnings / expiry / lease loss / renewal / stop");
}
