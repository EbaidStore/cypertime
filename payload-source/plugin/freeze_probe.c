#if !defined(CYBERTIME_PS4) && !defined(CYBERTIME_PS5)
#define _POSIX_C_SOURCE 200809L
#endif
#include "game_freeze.h"
#include <inttypes.h>
#include <stdio.h>
#include <signal.h>
#include <sys/stat.h>
#include <time.h>
static volatile sig_atomic_t quit=0;
static void stop(int sig){(void)sig;quit=1;}
int main(int argc,char **argv){
#ifdef CYBERTIME_PS4
    (void)argc;(void)argv;
    const char *config="/data/playtime-guard/lan.json";
#else
    if(argc!=2){fprintf(stderr,"Usage: freeze-probe PATH-TO-lan.json\n");return 2;}
    const char *config=argv[1];
#endif
    umask(077);signal(SIGINT,stop);signal(SIGTERM,stop);
    CtGameFreeze g;
    if(!ct_game_init(&g,config))return 1;
    int last=-1;
    int64_t output=0;
    /* Actual deterministic test-game state, not a process pause. */
    unsigned position=0;
    while(!quit){
        int64_t now=ct_gate_now();int allow=ct_game_can_step(&g,now);
        if(allow){position=(position+1)%100;ct_game_step_completed(&g);}
        ct_game_feedback(&g,now);
        if(last!=allow||now>=output){
            printf("%s ticks=%" PRIu64 " position=%u\n",allow?"PLAYING":"FROZEN",g.ticks,position);
            fflush(stdout);last=allow;output=now+1000;
        }
        struct timespec delay={0,50000000};nanosleep(&delay,NULL);
    }
    return 0;
}
