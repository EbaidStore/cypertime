#if !defined(CYBERTIME_PS4) && !defined(CYBERTIME_PS5)
#define _POSIX_C_SOURCE 200809L
#endif
#include "gate.h"
#include <ctype.h>
#include <fcntl.h>
#include <inttypes.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>
int64_t ct_gate_now(void){
    struct timespec t;
    if(clock_gettime(CLOCK_MONOTONIC,&t))return -1;
    return (int64_t)t.tv_sec*1000+t.tv_nsec/1000000;
}
static int boot_valid(const char *b){
    if(strlen(b)!=64)return 0;
    for(size_t i=0;i<64;i++)if(!isxdigit((unsigned char)b[i]))return 0;
    return 1;
}
int ct_gate_paths(const char *config,char *state,size_t ns,char *ack,size_t na){
    int a=snprintf(state,ns,"%s.gate",config),b=snprintf(ack,na,"%s.gate-ack",config);
    return a>=0&&b>=0&&(size_t)a<ns&&(size_t)b<na;
}
/* Local IPC only. Atomic rename prevents partially written messages. */
static int write_record(const char *path,const char *data){
    /* mkstemp/fdopen are unavailable in the PRX libc (SceLibcInternal); use O_EXCL + raw write. */
    static unsigned counter=0;
    char tmp[CT_GATE_PATH+48];
    int n=snprintf(tmp,sizeof tmp,"%s.tmp.%ld.%u",path,(long)getpid(),++counter);
    if(n<0||(size_t)n>=sizeof tmp)return 0;
    int fd=open(tmp,O_WRONLY|O_CREAT|O_EXCL|O_TRUNC,0644);if(fd<0)return 0;
#if defined(CYBERTIME_PS4) || defined(CYBERTIME_PS5)
    /* The game process (GoldHEN plugin) runs as a different user than the payload: it must be able
       to read what the payload publishes. Nothing secret is stored in these records. */
    fchmod(fd,0666);
#endif
    size_t len=strlen(data),off=0;int ok=1;
    while(off<len){ssize_t w=write(fd,data+off,len-off);if(w<=0){ok=0;break;}off+=(size_t)w;}
    if(close(fd))ok=0;
    if(ok&&!rename(tmp,path))return 1;
    unlink(tmp);return 0;
}
static int read_record(const char *path,char *buf,size_t cap){
    FILE *f=fopen(path,"r");if(!f)return 0;
    size_t n=fread(buf,1,cap-1,f);
    int ok=!ferror(f)&&feof(f)&&n>0&&!memchr(buf,0,n);
    if(fclose(f))ok=0;
    if(!ok)return 0;
    buf[n]=0;
    return 1;
}
int ct_gate_write(const char *path,const CtGate *g){
    char s[256];
    if(!boot_valid(g->boot)||g->revision==0||(g->allow!=0&&g->allow!=1)||g->until_ms<0)return 0;
    int n=snprintf(s,sizeof s,"CTG1 %s %" PRIu64 " %d %" PRId64 "\n",g->boot,g->revision,g->allow,g->until_ms);
    return n>0&&(size_t)n<sizeof s&&write_record(path,s);
}
int ct_gate_read(const char *path,CtGate *g){
    char s[256],extra;CtGate t={0};
    if(!read_record(path,s,sizeof s))return 0;
    if(sscanf(s,"CTG1 %64s %" SCNu64 " %d %" SCNd64 " %c",t.boot,&t.revision,&t.allow,&t.until_ms,&extra)!=4
        ||!boot_valid(t.boot)||!t.revision||(t.allow!=0&&t.allow!=1)||t.until_ms<0)return 0;
    *g=t;return 1;
}
int ct_gate_ack_write(const char *path,const CtGateAck *a){
    char s[256];
    if(!boot_valid(a->boot)||!a->revision||(a->applied_allow!=0&&a->applied_allow!=1)||a->observed_ms<0)return 0;
    int n=snprintf(s,sizeof s,"CTA1 %s %" PRIu64 " %d %" PRId64 " %" PRIu64 "\n",a->boot,a->revision,a->applied_allow,a->observed_ms,a->ticks);
    return n>0&&(size_t)n<sizeof s&&write_record(path,s);
}
int ct_gate_ack_read(const char *path,CtGateAck *a){
    char s[256],extra;CtGateAck t={0};
    if(!read_record(path,s,sizeof s))return 0;
    if(sscanf(s,"CTA1 %64s %" SCNu64 " %d %" SCNd64 " %" SCNu64 " %c",t.boot,&t.revision,&t.applied_allow,&t.observed_ms,&t.ticks,&extra)!=5
        ||!boot_valid(t.boot)||!t.revision||(t.applied_allow!=0&&t.applied_allow!=1)||t.observed_ms<0)return 0;
    *a=t;return 1;
}
int ct_gate_allowed(const CtGate *g,int64_t now){
    /* A stale, missing, invalid or unexpectedly long authorization is never valid. */
    return now>=0&&g->allow&&g->until_ms>now&&g->until_ms-now<=5000;
}
int ct_gate_ack_matches(const CtGate *g,const CtGateAck *a,int64_t now){
    return now>=0&&a->observed_ms>=0&&a->observed_ms<=now&&now-a->observed_ms<=2500
        &&!strcmp(g->boot,a->boot)&&g->revision==a->revision&&ct_gate_allowed(g,now)==a->applied_allow;
}
