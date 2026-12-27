#if !defined(CYBERTIME_PS4) && !defined(CYBERTIME_PS5)
#define _POSIX_C_SOURCE 200809L
#endif
#include "input_gate.h"
#include <stdio.h>
#include <sys/stat.h>
#include <string.h>
int ct_input_paths(const char *c,char *a,size_t na,char *b,size_t nb){
    int x=snprintf(a,na,"%s.input-arm",c),y=snprintf(b,nb,"%s.input-ack",c);
    return x>=0&&y>=0&&(size_t)x<na&&(size_t)y<nb;
}
int ct_input_armed(const char *p){
    char b[64];FILE *f=fopen(p,"r");if(!f)return 0;
    size_t n=fread(b,1,sizeof b-1,f);
    int valid=feof(f)&&!ferror(f)&&!memchr(b,0,n);fclose(f);
    b[n]=0;return valid&&(!strcmp(b,CT_INPUT_ARM_TEXT)||!strcmp(b,CT_INPUT_ARM_TEXT "\n")||!strcmp(b,CT_INPUT_ARM_TEXT "\r\n"));
}
int ct_input_init(CtInputGate *p,const char *c){
    memset(p,0,sizeof *p);p->last_ack=-1;p->last_allowed=-1;
    char unused[CT_GATE_PATH];
    return ct_gate_paths(c,p->gate_path,sizeof p->gate_path,unused,sizeof unused)&&
        ct_input_paths(c,p->arm_path,sizeof p->arm_path,p->ack_path,sizeof p->ack_path);
}
int ct_input_allow(CtInputGate *p,int64_t now){
    if(now<0)return !p->armed;
    if(now>=p->next_poll){
        p->armed=ct_input_armed(p->arm_path);
        p->valid=ct_gate_read(p->gate_path,&p->grant);
        p->next_poll=now+100;
    }
    /* Explicit arm marker is needed for this experimental plugin.
       Removing it restores gameplay. Armed + no fresh authorization locks. */
    return !p->armed||(p->valid&&ct_gate_allowed(&p->grant,now));
}
int ct_input_sample(CtInputGate *p,int allow,int64_t now){
    if(!p->armed||!p->valid||now<0)return 0;
    p->samples++;
    if(p->last_revision==p->grant.revision&&p->last_allowed==allow&&!strcmp(p->last_boot,p->grant.boot)&&
       p->last_ack>=0&&now-p->last_ack<750)return 1;
    CtGateAck a={0};
    memcpy(a.boot,p->grant.boot,sizeof a.boot);a.revision=p->grant.revision;a.applied_allow=allow;a.observed_ms=now;a.ticks=p->samples;
    if(!ct_gate_ack_write(p->ack_path,&a))return 0;
    memcpy(p->last_boot,a.boot,sizeof p->last_boot);p->last_revision=a.revision;p->last_allowed=allow;p->last_ack=now;
    return 1;
}

void ct_pads_note(CtPads *p,int32_t handle,int connected,int64_t now){
    if(!connected||now<0)return;
    int free_slot=-1,oldest=0;
    for(int i=0;i<CT_PADS_MAX;i++){
        if(p->seen[i]&&p->handle[i]==handle){p->seen[i]=now;return;}
        if(!p->seen[i]&&free_slot<0)free_slot=i;
        if(p->seen[i]<p->seen[oldest])oldest=i;
    }
    int slot=free_slot>=0?free_slot:oldest;
    p->handle[slot]=handle;p->seen[slot]=now;
}
int ct_pads_count(const CtPads *p,int64_t now){
    int n=0;
    for(int i=0;i<CT_PADS_MAX;i++)if(p->seen[i]&&now-p->seen[i]<=CT_PADS_WINDOW_MS)n++;
    return n;
}
int ct_pads_path(const char *c,char *out,size_t size){int n=snprintf(out,size,"%s.input-pads",c);return n>=0&&(size_t)n<size;}
int ct_pads_write(const char *path,int count,int64_t now){
    if(count<0||count>CT_PADS_MAX||now<0)return 0;
    char tmp[CT_GATE_PATH+16],line[64];
    int n=snprintf(tmp,sizeof tmp,"%s.tmp",path),m=snprintf(line,sizeof line,"CTP1 %d %lld\n",count,(long long)now);
    if(n<0||(size_t)n>=sizeof tmp||m<0||(size_t)m>=sizeof line)return 0;
    FILE *f=fopen(tmp,"w");if(!f)return 0;
    int ok=fputs(line,f)>=0;if(fclose(f))ok=0;
    if(ok&&!rename(tmp,path))return 1;
    remove(tmp);return 0;
}
int ct_pads_read(const char *path,int64_t now,int64_t max_age){
    char b[64];FILE *f=fopen(path,"r");if(!f)return -1;
    size_t n=fread(b,1,sizeof b-1,f);fclose(f);b[n]=0;
    int count;long long at;char extra;
    if(sscanf(b,"CTP1 %d %lld %c",&count,&at,&extra)!=2||count<0||count>CT_PADS_MAX||at<0||at>now||now-at>max_age)return -1;
    return count;
}
int ct_input_arm_write(const char *arm_path){
    if(ct_input_armed(arm_path))return 1;
    FILE *f=fopen(arm_path,"w");if(!f)return 0;
    int ok=fputs(CT_INPUT_ARM_TEXT "\n",f)>=0;if(fclose(f))ok=0;
#if defined(CYBERTIME_PS4) || defined(CYBERTIME_PS5)
    chmod(arm_path,0666);
#endif
    return ok;
}
