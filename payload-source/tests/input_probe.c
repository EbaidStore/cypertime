#define _POSIX_C_SOURCE 200809L
#include "input_gate.h"
#include "../goldhen/pad_neutral.h"
#include <assert.h>
#include <stdio.h>
#include <stdint.h>
#include <signal.h>
#include <time.h>
#include <sys/stat.h>
#include <stdlib.h>
/* Mock of public named SDK fields solely for neutralization tests, not PS4 ABI. */
typedef struct {uint8_t x,y;} Stick;
typedef struct {float x,y,z,w;} Vec;
typedef struct {
 uint32_t buttons;Stick leftStick,rightStick;struct{uint8_t l2,r2;} analogButtons;
 Vec quat,vel,acell;struct{uint8_t fingers;} touch;
 uint8_t connected;uint64_t timestamp;uint8_t unknown[16];
} TestPad;
static volatile sig_atomic_t quit;
static void stop(int sig){(void)sig;quit=1;}
int main(int argc,char **argv){
 if(argc!=2)return 2;
 CtInputGate input;if(!ct_input_init(&input,argv[1]))return 1;
 /* Simulated controllers: CT_TEST_PADS (default 1) handles return connected data each frame, like a game reading every pad. */
 CtPads pads={0};char pads_path[CT_GATE_PATH];if(!ct_pads_path(argv[1],pads_path,sizeof pads_path))return 1;
 const char *env=getenv("CT_TEST_PADS");int npads=env?atoi(env):1;int64_t pads_next=0;
 signal(SIGTERM,stop);signal(SIGINT,stop);umask(077);
 uint64_t frames=0,commands=0;int last=-1;int64_t next=0;
 while(!quit){
    TestPad p={.buttons=0x4000,.leftStick={255,0},.rightStick={0,255},.analogButtons={255,128},.quat={1,2,3,4},.vel={1,2,3,0},.acell={1,2,3,0},.touch={2},.connected=1,.timestamp=frames,.unknown={0xab}};
    int64_t now=ct_gate_now();
    {char k[CT_GATE_PATH+8];snprintf(k,sizeof k,"%s.pads-n",argv[1]);FILE *pf=fopen(k,"r");if(pf){if(fscanf(pf,"%d",&npads)!=1)npads=1;fclose(pf);}}
    for(int h=0;h<npads;h++)ct_pads_note(&pads,100+h,1,now);
    if(now>=pads_next){ct_pads_write(pads_path,ct_pads_count(&pads,now),now);pads_next=now+500;}
    int allow=ct_input_allow(&input,now);
    if(!allow){CT_PAD_NEUTRAL(&p);assert(p.buttons==0&&p.leftStick.x==128&&p.leftStick.y==128&&p.rightStick.x==128&&p.rightStick.y==128&&p.analogButtons.l2==0&&p.analogButtons.r2==0&&p.touch.fingers==0&&p.quat.w==1&&p.vel.x==0&&p.acell.x==0);}
    else assert(p.buttons==0x4000&&p.leftStick.x==255&&p.analogButtons.l2==255);
    assert(p.connected==1&&p.timestamp==frames&&p.unknown[0]==0xab);
    frames++;if(p.buttons)commands++;
    ct_input_sample(&input,allow,now);
    if(last!=allow||now>=next){
       printf("%s frames=%llu commands=%llu connected=%d\n",allow?"UNLOCKED":"LOCKED",(unsigned long long)frames,(unsigned long long)commands,p.connected);
       fflush(stdout);last=allow;next=now+500;
    }
    struct timespec delay={0,50000000};nanosleep(&delay,NULL);
 }
 return 0;
}
