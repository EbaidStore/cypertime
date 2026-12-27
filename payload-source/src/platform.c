#include <stdio.h>
#include <string.h>
#include <stddef.h>
#if defined(CYBERTIME_PS4) || defined(CYBERTIME_PS5)
/* System notification on the TV (same request layout on PS4 and PS5: 45 header bytes, then the text). */
extern int sceKernelSendNotificationRequest(int,void *,size_t,int);
#ifdef CYBERTIME_PS5
const char *ct_platform(void){return "ps5";}
#else
const char *ct_platform(void){return "ps4";}
#endif
int ct_notify(const char *s){
    union { unsigned long long alignment; unsigned char bytes[3120]; } request;
    memset(&request,0,sizeof request);
    snprintf((char*)request.bytes+45,1024,"%s",s);
    int rc=sceKernelSendNotificationRequest(0,&request,sizeof request.bytes,0);
    fprintf(stderr,"CyberTime notification result: %d\n",rc);
    return rc==0;
}
#else
const char *ct_platform(void){return "linux-test";}
int ct_notify(const char *s){fprintf(stdout,"[SIMULATED NOTIFICATION] %s\n",s);fflush(stdout);return 1;}
#endif
