#include <assert.h>
#include <stdio.h>
#include "../goldhen/controller_count.c"
static int32_t handles[4]={0,1,2,3}, connected[4]={1,1,1,1};
static int fail_list, fail_info=-1, n=4;
int32_t sceUserServiceGetLoginUserIdList(OrbisUserServiceLoginUserIdList *u){
    for(int i=0;i<n;i++)u->userId[i]=i+10;
    return fail_list;
}
int32_t scePadGetHandle(int32_t id,uint32_t type,uint32_t idx){
    assert(type==0 && !idx && id>=10 && id<=13);
    return handles[id-10];
}
int32_t scePadGetControllerInformation(int32_t h,CtControllerInfo *p){
    p->connected=connected[h];return h==fail_info?-1:0;
}
int main(void){
    for(n=1;n<=4;n++)assert(ct_connected_pads()==n);
    n=4; connected[3]=0;assert(ct_connected_pads()==3);
    handles[2]=1;assert(ct_connected_pads()==2);
    handles[2]=-1;assert(ct_connected_pads()==-1);
    handles[2]=2;fail_info=1;assert(ct_connected_pads()==-1);
    fail_info=-1;connected[0]=2;assert(ct_connected_pads()==-1);
    connected[0]=1;fail_list=-1;assert(ct_connected_pads()==-1);
    n=0;fail_list=0;assert(ct_connected_pads()==-1);
    puts("PASS: 11 controller status scenarios");
}
