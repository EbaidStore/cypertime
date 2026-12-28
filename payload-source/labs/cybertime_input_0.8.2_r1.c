/*
 * CyberTime GoldHEN plugin (runs inside every game, enabled through plugins.ini [default]).
 *  - Controller lock: while the shop has no paid time open, pad reads are neutralised.
 *  - TV panel: the bill / "no time - go to the cashier" picture is drawn over the game.
 *  - Liveness: writes /data/cybertime/plugin-alive every second so the payload knows this game is
 *    covered; a game without a live plugin is frozen by the payload instead.
 * Everything shared with the payload lives in /data/cybertime (world readable, nothing secret).
 * Validate on hardware per firmware and per game.
 */
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <stdlib.h>
#include <stdatomic.h>
#include <sys/stat.h>
#include <unistd.h>
#include <time.h>
#include <orbis/Pad.h>
#include <orbis/VideoOut.h>
#include <orbis/libkernel.h>
#include "plugin_common.h"
#include "../src/input_gate.h"
#include "pad_neutral.h"
#include "tv_overlay.h"
#include "rc5_policy.h"

attr_public const char *g_pluginName="CyberTime";
attr_public const char *g_pluginDesc="Shop timer: controller lock and bill on screen";
attr_public const char *g_pluginAuth="CyberTime";
attr_public uint32_t g_pluginVersion=0x00000500;

#define CT_STATE_BASE "/data/cybertime/gate"
#define CT_OVERLAY "/data/cybertime/overlay.bin"
#define CT_ALIVE "/data/cybertime/plugin-alive"
/* Competitor-style: the server writes these over FTP, the plugin reads them directly — no payload
   process needed. ps4lock.cmd = "seq locked mode seconds flags"; heartbeat proves the plugin runs. */
#define CT_CMD "/data/cybertime/ps4lock.cmd"
#define CT_HEARTBEAT "/data/cybertime/heartbeat"
#define CT_NOTIFY "/data/cybertime/notify.txt"
#define CT_VERSION_FILE "/data/cybertime/plugin.version"  /* so the user can confirm which plugin is loaded */
#define CT_STATE_FILE "/data/cybertime/ps4lock.state"     /* persisted lock state, competitor-style */
#define CT_PLUGIN_VERSION "cybertime-plugin-0.8.2-r1"
/* Video hooks capture the game's display buffers and draw the panel. Their detour trampolines work on this
   console (unlike the pad ones), so they are installed normally in plugin_load. The panel is painted by a
   dedicated thread that blocks on the video FLIP EVENT (the competitor's method) and draws into the buffer
   the instant it is shown — flicker-free. */
#define CT_VIDEO_HOOKS 1
/* Both pad hooks are installed ONLY while locked and NEVER call the original (no trampoline), so the freeze
   is gone and it is safe to hook both to cover whichever function the game uses. */
#define CT_HOOK_PADREAD 1
#define CT_DRAWFLAG "/data/cybertime/draw_panel"
/* -1 = no command file (fall back to the payload gate); 0 = unlocked; 1 = locked. */
static atomic_int cmd_lock=-1;
#define CT_LOG "/data/cybertime/plugin.log"
/* Every step is logged so the cashier's "device check" shows exactly where it stops. */
static void plog(const char *msg){
    FILE *f=fopen(CT_LOG,"a");if(!f)return;
    fprintf(f,"pid %d: %s\n",(int)getpid(),msg);fclose(f);
}

/* Imports are kept to exactly the set the competitor's working plugin uses (libScePad, libSceVideoOut,
   libkernel, libSceLibcInternal). An earlier build added a libSceGnmDriver import (to hook the GPU flip)
   and that extra dependency stopped GoldHEN from loading the plugin at all — no "Loaded" notification,
   nothing ran. Reverted: we draw by polling sceVideoOutGetFlipStatus, the same method the competitor
   uses, and the out-of-bounds write that used to crash the game is now prevented inside ct_blit. */
#if CT_HOOK_PADREAD
HOOK_INIT(scePadRead);
#endif
HOOK_INIT(scePadReadState);
HOOK_INIT(sceVideoOutRegisterBuffers);
HOOK_INIT(sceVideoOutSubmitFlip);
HOOK_INIT(sceVideoOutClose);

/* ---------------- controller lock ---------------- */
static atomic_flag busy=ATOMIC_FLAG_INIT;
static atomic_int enabled=0;
static atomic_uint filter_calls=0;   /* diagnostics: how many times the pad hook ran (is the game using it?) */
static atomic_int last_neutralized=0;/* diagnostics: did the last filter call zero the pad? */
static atomic_uint hook_entries=0;   /* diagnostics: how many times EITHER pad hook was entered (before result check) */
static atomic_int last_rs_result=12345;/* diagnostics: last raw return of scePadReadState (0=ok; other=why filter skipped) */
static atomic_int gate_locked=0;           /* worker-computed fallback lock (used only when no server cmd) */
static _Atomic int64_t now_cached=0;       /* worker refreshes this; the hook must not call the clock itself */
static atomic_int pad_hook_on=0;           /* are the pad detours installed right now? (worker sets, unload reads) */
static CtPads pads;
static char pads_path[CT_GATE_PATH];

/* Runs inside scePadRead/scePadReadState, on the GAME's thread — which may hold a kernel spin lock when it
   reads the pad. ANY syscall here (a file open, even clock_gettime) faults as "copyin: has nonsleeping lock"
   and crashes the game. So this is strictly syscall-free: it only reads atomics and zeroes the pad. Every
   file/clock operation lives on the worker thread. (This is exactly how the competitor's plugin stays safe.) */
/* These hooks are installed ONLY while the lock is active (see the worker) and they NEVER call the original
   function. GoldHEN's trampoline (HOOK_CONTINUE) copies the original prologue to a new address without
   relocating its RIP-relative instructions, so for libScePad it jumps to a wrong address and hangs the game
   (the freeze we chased for many builds). By never calling it, we avoid it entirely: when locked we just
   write a neutral pad and return success; when unlocked the hook is removed, so the game reads the real
   controller directly and runs exactly as if the plugin were not there. Syscall-free (only atomics + a
   memory write to the caller's buffer), so safe on the game's thread. */
int32_t scePadReadState_hook(int32_t handle,OrbisPadData *data){
    (void)handle;
    atomic_fetch_add(&hook_entries,1);
    atomic_fetch_add(&filter_calls,1);
    atomic_store(&last_neutralized,1);
    if(data) CT_PAD_NEUTRAL(data);
    return 0;   /* success, neutral state (controller connected, nothing pressed) */
}
#if CT_HOOK_PADREAD
int32_t scePadRead_hook(int32_t handle,OrbisPadData *data,int32_t count){
    (void)handle;
    atomic_fetch_add(&hook_entries,1);
    atomic_fetch_add(&filter_calls,1);
    atomic_store(&last_neutralized,1);
    if(data&&count>0){ CT_PAD_NEUTRAL(&data[0]); return 1; }   /* one neutral sample */
    return 0;
}
#endif

/* ---------------- TV panel ---------------- */
#define CT_MAX_BUFFERS 16
static struct {
    void *addr[CT_MAX_BUFFERS];
    OrbisVideoOutBufferAttribute attr;
    int handle,valid;
} fb;
static CtImage panel;
static atomic_int panel_on=0;
static atomic_flag drawing=ATOMIC_FLAG_INIT;
static int neo=0;
static _Atomic int64_t recent_cpu_flip=0;

static void draw_into(int index){
    if(index<0||index>=CT_MAX_BUFFERS||!fb.valid||!fb.addr[index]||!panel.px)return;
    CtSurface s={(uint8_t*)fb.addr[index],fb.attr.width,fb.attr.height,
        fb.attr.pixelPitch?fb.attr.pixelPitch:fb.attr.width,(uint32_t)fb.attr.format,fb.attr.tmode==0,neo};
    ct_blit(&s,&panel);
    /* No file I/O from the game/video hook. */
}
int sceVideoOutRegisterBuffers_hook(int handle,int start,void * const *addrs,int num,const OrbisVideoOutBufferAttribute *attr){
    int r=HOOK_CONTINUE(sceVideoOutRegisterBuffers,int (*)(int,int,void * const *,int,const OrbisVideoOutBufferAttribute*),handle,start,addrs,num,attr);
    if(r>=0&&addrs&&attr&&start>=0){
        /* Syscall-free: this runs on the game's thread. Just capture the buffers/geometry (pure memory),
           never log or touch files here, or the game can crash with "copyin: has nonsleeping lock". */
        for(int i=0;i<num&&start+i<CT_MAX_BUFFERS;i++)fb.addr[start+i]=addrs[i];
        fb.attr=*attr;fb.handle=handle;fb.valid=1;
    }
    return r;
}
/* CPU flips: the frame is complete when the game calls this, so the panel goes on before it shows. */
int sceVideoOutSubmitFlip_hook(int handle,int index,unsigned int mode,int64_t arg){
    if(atomic_load(&panel_on)&&handle==fb.handle&&!atomic_flag_test_and_set(&drawing)){
        draw_into(index);atomic_store(&recent_cpu_flip,atomic_load(&now_cached));atomic_flag_clear(&drawing);
    }
    return HOOK_CONTINUE(sceVideoOutSubmitFlip,int (*)(int,int,unsigned int,int64_t),handle,index,mode,arg);
}
/* When the game closes its video output (teardown/exit), stop drawing immediately and invalidate the
   buffers under the draw lock, so the worker never writes into memory the game is about to free (the
   crash the user saw on closing the game). This is our equivalent of the competitor's teardown event. */
int sceVideoOutClose_hook(int handle){
    if(handle==fb.handle){ while(atomic_flag_test_and_set(&drawing))sceKernelUsleep(50); fb.valid=0; atomic_flag_clear(&drawing); }
    return HOOK_CONTINUE(sceVideoOutClose,int (*)(int),handle);
}

static void load_panel(void){
    static struct stat last;
    struct stat st;
    if(stat(CT_OVERLAY,&st)){
        if(panel.px){while(atomic_flag_test_and_set(&drawing))sceKernelUsleep(100);ct_image_free(&panel);atomic_flag_clear(&drawing);}
        memset(&last,0,sizeof last);return;
    }
    if(st.st_size==last.st_size&&st.st_mtime==last.st_mtime&&panel.px)return;
    if(st.st_size<12||st.st_size>(8<<20))return;
    FILE *f=fopen(CT_OVERLAY,"rb");if(!f)return;
    uint8_t *data=malloc((size_t)st.st_size);
    size_t n=data?fread(data,1,(size_t)st.st_size,f):0;fclose(f);
    CtImage next;
    if(data&&n==(size_t)st.st_size&&ct_image_decode(data,n,&next)){
        plog("panel loaded");
        while(atomic_flag_test_and_set(&drawing))sceKernelUsleep(100);
        ct_image_free(&panel);panel=next;
        atomic_flag_clear(&drawing);
        last=st;
    }
    free(data);
}

/* The centered picture is drawn straight into the game's display buffer, which is fragile across
   games (wrong tiling/geometry can corrupt memory and crash the game: CE-34878-0). It is therefore
   OFF unless the file /data/cybertime/draw_panel exists. The lock message is shown the safe way
   instead — a PlayStation system notification, which never touches the game's framebuffer. */
static atomic_int draw_panel=0;
static void check_draw_flag(void){ struct stat st; atomic_store(&draw_panel, stat(CT_DRAWFLAG,&st)==0?1:0); }

/* Safe on-screen message while locked: a PS notification with the bill text the server writes. */
static void notify_bill(void){
    char text[300]; text[0]=0; size_t n=0;
    FILE *f=fopen(CT_NOTIFY,"r");
    if(f){ n=fread(text,1,sizeof text-1,f); fclose(f); text[n]=0;
        while(n&&(text[n-1]=='\n'||text[n-1]=='\r'||text[n-1]==' '))text[--n]=0; }
    if(!text[0]) snprintf(text,sizeof text,"\xE2\x9B\x94 \xD9\x84\xD8\xA7 \xD9\x8A\xD9\x88\xD8\xAC\xD8\xAF \xD9\x88\xD9\x82\xD8\xAA \xE2\x80\x94 \xD8\xAA\xD9\x88\xD8\xAC\xD9\x87 \xD9\x84\xD9\x84\xD9\x83\xD8\xA7\xD8\xB4\xD9\x8A\xD8\xB1");
    NotifyStatic(TEX_ICON_SYSTEM,text);
}

/* Reads the server's command file (written over FTP). Sets cmd_lock: -1 none, 0 unlocked, 1 locked. */
static long long lease_expiry=0;
static int lease_required=0;
static void read_cmd(void){
    if(lease_required && (lease_expiry<=0 || (long long)time(NULL)>=lease_expiry))
        atomic_store(&cmd_lock,1);
    FILE *f=fopen(CT_CMD,"r");
    /* Keep the LAST known command on a transient read miss (file being rewritten over FTP, etc.) instead of
       dropping to -1. Once the server has said lock/unlock, that stands until it says otherwise. */
    if(!f)return;
    char b[128];size_t n=fread(b,1,sizeof b-1,f);fclose(f);b[n]=0;
    long long seq=0;int locked=0,mode=0;long long secs=0;int flags=0;
    int fields=sscanf(b,"%lld %d %d %lld %d",&seq,&locked,&mode,&secs,&flags);
    if(fields>=2){
        if(fields==5 && flags==1){
            lease_required=1; lease_expiry=secs;
            long long utc=(long long)time(NULL);
            /* Never accept an expired lease, or an implausibly far future one. */
            atomic_store(&cmd_lock,ct_rc5_lease_locked(locked,secs,utc));
        } else if(!lease_required) atomic_store(&cmd_lock,locked?1:0);
        else if(locked) atomic_store(&cmd_lock,1);
    }
}
/* Background thread: liveness, panel file, and drawing for games that flip on the GPU
   (sceGnmSubmitAndFlip): the panel is put on the buffer that is being shown, right after each flip. */
static atomic_int running=0;
static void *worker(void *arg){
    (void)arg;
    /* Load-time setup moved out of plugin_load (see the note there): these touch the filesystem / send a
       notification, which is only safe once the plugin is fully loaded and no GoldHEN lock is held. */
    mkdir("/data/cybertime",0777);
    ct_pads_path(CT_STATE_BASE,pads_path,sizeof pads_path);
    plog("plugin loaded (worker up)");
    /* Hooks are NOT installed up front. They are installed only while the lock is ON and removed when it is
       OFF (see the loop below). Installing patches the function to jump to our hook; removing restores the
       original bytes. While unlocked there is no patch at all, so the game runs untouched. */
    atomic_store(&enabled,1);
    plog("worker ready (hooks install on lock)");
    NotifyStatic("cxml://psnotification/tex_icon_system","سيبر تايم: الجهاز متصل بالسيستم");
    /* Version marker: download /data/cybertime/plugin.version over FTP to confirm THIS build is the one the
       console actually loaded (settles the recurring "did the new plugin install?" question). */
    { FILE *v=fopen(CT_VERSION_FILE,"w"); if(v){fprintf(v,"%s\n",CT_PLUGIN_VERSION);fclose(v);} }
    /* Competitor-style persistence: start from the last known lock state so a game relaunch does not briefly
       free the controller before the server's next command lands. Default to LOCKED if there is no state yet. */
    { int l=1; FILE *st=fopen(CT_STATE_FILE,"r"); if(st){ if(fscanf(st,"%d",&l)!=1) l=1; fclose(st);} atomic_store(&cmd_lock,l?1:0); }
    int persisted=atomic_load(&cmd_lock);
    CtInputGate tv;
    if(!ct_input_init(&tv,CT_STATE_BASE))return NULL;
    int64_t next_alive=0,next_file=0,next_pads=0;unsigned hb=0;int was_locked=0;
    while(atomic_load(&running)){
        int64_t now=ct_gate_now();
        atomic_store(&now_cached,now);   /* the pad hook reads this instead of calling the clock itself */
        read_cmd();
        /* Persist the lock state only when it actually changes (not every tick), competitor-style. */
        { int cur=atomic_load(&cmd_lock); if(cur>=0&&cur!=persisted){ FILE *st=fopen(CT_STATE_FILE ".tmp","w"); if(st){fprintf(st,"%d\n",cur);fclose(st);rename(CT_STATE_FILE ".tmp",CT_STATE_FILE);} persisted=cur; } }
        /* Fallback gate (only used when there is no server command): computed here, on the worker thread,
           where file I/O is safe. The hook just reads the result (gate_locked). */
        { int allow=ct_input_allow(&tv,now); atomic_store(&gate_locked, tv.armed&&!allow?1:0); ct_input_sample(&tv,allow,now); }
        /* Controller count for multi/double pricing: read the shared pad table and write it to disk.
           (Live controller scanning is temporarily disabled; see 0.8.1 note.) */
        if(now>=next_pads){ int cnt; if(!atomic_flag_test_and_set_explicit(&busy,memory_order_acquire)){ cnt=ct_pads_count(&pads,now); atomic_flag_clear_explicit(&busy,memory_order_release); ct_pads_write(pads_path,cnt,now);} next_pads=now+1000; }
        if(now>=next_alive){
            FILE *f=fopen(CT_ALIVE ".tmp","w");
            if(f){fprintf(f,"CTA1 %d %lld\n",(int)getpid(),(long long)now);fclose(f);rename(CT_ALIVE ".tmp",CT_ALIVE);}
            /* Heartbeat the server reads over FTP to confirm the plugin is alive in-game. */
            FILE *h=fopen(CT_HEARTBEAT ".tmp","w");
            if(h){fprintf(h,"%u %lld\n",++hb,(long long)now);fclose(h);rename(CT_HEARTBEAT ".tmp",CT_HEARTBEAT);}
            /* Diagnostics the user can pull over FTP: what the plugin actually decides each second.
               cmd = value read from ps4lock.cmd (-1 none, 0 unlock, 1 lock); gate = local fallback;
               locked = final decision; padreads = how many times the game called our pad hook (if this
               stops growing, the game is reading the controller through a path we are not hooking). */
            FILE *s=fopen("/data/cybertime/state.log.tmp","w");
            if(s){fprintf(s,"cmd=%d gate=%d locked=%d padreads=%u hookentries=%u rsresult=%d lastneutral=%d panel_on=%d fb=%d t=%lld\n",
                atomic_load(&cmd_lock),atomic_load(&gate_locked),
                (atomic_load(&cmd_lock)>=0?(atomic_load(&cmd_lock)==1):atomic_load(&gate_locked)),
                atomic_load(&filter_calls),atomic_load(&hook_entries),atomic_load(&last_rs_result),atomic_load(&last_neutralized),
                atomic_load(&panel_on),fb.valid,(long long)now);
                fclose(s);rename("/data/cybertime/state.log.tmp","/data/cybertime/state.log");}
            next_alive=now+1000;
        }
        if(now>=next_file){load_panel();check_draw_flag();next_file=now+500;}
        int cl=atomic_load(&cmd_lock);
        int locked=cl>=0?(cl==1):atomic_load(&gate_locked);
        /* Install the pad detours only while locked; remove them when unlocked. The hooks never call the
           original (its trampoline hangs), so installing is only ever done to neutralize input, and removing
           hands the real controller straight back to the game. Reconstruct fresh each time (Construct resets
           the Detour struct; Destroy restores the original bytes and frees the stub). */
        if(locked&&!atomic_load(&pad_hook_on)){
            Detour_Construct(&Detour_scePadReadState,DetourMode_x64);
            Detour_DetourFunction(&Detour_scePadReadState,(uint64_t)scePadReadState,(void*)&scePadReadState_hook);
#if CT_HOOK_PADREAD
            Detour_Construct(&Detour_scePadRead,DetourMode_x64);
            Detour_DetourFunction(&Detour_scePadRead,(uint64_t)scePadRead,(void*)&scePadRead_hook);
#endif
            atomic_store(&pad_hook_on,1); plog("pad lock ON (hooks installed)");
        }else if(!locked&&atomic_load(&pad_hook_on)){
            Detour_Destroy(&Detour_scePadReadState);
            Detour_Construct(&Detour_scePadReadState,DetourMode_x64); /* reset struct so a later Destroy is safe */
#if CT_HOOK_PADREAD
            Detour_Destroy(&Detour_scePadRead);
            Detour_Construct(&Detour_scePadRead,DetourMode_x64);
#endif
            atomic_store(&pad_hook_on,0); plog("pad lock OFF (hooks removed)");
        }
        /* Show the "no time - go to the cashier" message safely, as a PS notification, when the lock
           turns on and every 5s while it stays on. No framebuffer writes, so the game never crashes. */
        /* Notify ONLY on a change of state, never repeatedly. Time just ran out -> show the bill once; time
           was just added -> one "your time started" note. No per-second spam. */
        if(locked&&!was_locked){ notify_bill(); was_locked=1; }
        else if(!locked&&was_locked){ NotifyStatic(TEX_ICON_SYSTEM,"\xE2\x9C\x85 \xD8\xB3\xD9\x8A\xD8\xA8\xD8\xB1 \xD8\xAA\xD8\xA7\xD9\x8A\xD9\x85: \xD9\x88\xD9\x82\xD8\xAA\xD9\x83 \xD8\xA8\xD8\xAF\xD8\xA3"); was_locked=0; }
        /* The panel shows whenever the controller is locked. The dedicated draw thread (below) paints it on
           every flip; here we just publish the on/off flag. ct_blit is bounds-guarded, so a write can never
           land outside the buffer (no CE-34878-0). draw_panel, if the file exists, forces it on for testing. */
        atomic_store(&panel_on, (locked||atomic_load(&draw_panel)) && panel.px);
        sceKernelUsleep(20000);
    }
    return NULL;
}

/* Dedicated drawing thread: block on the video-out FLIP EVENT and paint the panel into the buffer being
   shown, the instant a flip happens. One draw per frame at the exact moment -> no flicker. Works whatever
   the game uses to present (sceVideoOutSubmitFlip or GNM), because the flip event is raised either way. */
static void *draw_thread(void *arg){
    (void)arg;
    OrbisKernelEqueue eq=0; sceKernelCreateEqueue(&eq,"ct_flip");
    int added_for=-1;
    while(atomic_load(&running)){
        int h=fb.valid?fb.handle:-1;
        if(h>=0 && added_for!=h){ if(sceVideoOutAddFlipEvent(eq,h,0)==0) added_for=h; }
        OrbisKernelEvent ev; int out=0; OrbisKernelUseconds to=100000;
        if(added_for>=0) { if(sceKernelWaitEqueue(eq,&ev,1,&out,&to)!=0 || out<=0)continue; }
        else { sceKernelUsleep(10000); continue; }
        /* CPU submitted frames already have a panel. Only fallback to actual flip events
           for GPU submission paths; do not redraw scanout after every queue timeout. */
        int64_t cpu=atomic_load(&recent_cpu_flip), now=atomic_load(&now_cached);
        if(!ct_rc5_event_draw(out>0,cpu,now))continue;
        if(atomic_load(&panel_on) && fb.valid && panel.px){
            OrbisVideoOutFlipStatus st; memset(&st,0,sizeof st);
            if(sceVideoOutGetFlipStatus(fb.handle,&st)==0 && st.currentBuffer>=0){
                if(!atomic_flag_test_and_set(&drawing)){ draw_into(st.currentBuffer); atomic_flag_clear(&drawing); }
            }
        }
    }
    return NULL;
}

attr_public int32_t plugin_load(int32_t argc,const char *argv[]){
    (void)argc;(void)argv;
    /* MINIMAL on purpose. GoldHEN calls plugin_load during module load while it holds a kernel spin
       (nonsleeping) lock. ANY syscall that makes the kernel copyin a user buffer here — a file open
       (fopen/plog), mkdir, or a notification — faults as "copyin: has nonsleeping lock" and crashes the
       game the instant it launches. So this does only lock-safe work: read the neo flag (scalar) and start
       the worker thread (scalar args). Everything else — filesystem, notifications, and installing/removing
       the pad hooks — happens on the worker after this returns and the load lock is released. */
    neo=sceKernelIsNeoMode()?1:0;
    /* PAD hooks are NOT installed here: their trampolines hang on this console, so the worker installs them
       dynamically only while locked and they never call the original. VIDEO hooks are different — their
       trampolines work — so we install them here (scalar args: mmap + patch, lock-safe) to capture the game's
       display buffers from its first sceVideoOutRegisterBuffers call. */
#if CT_VIDEO_HOOKS
    #define CT_VHOOK(name) do { Detour_Construct(&(Detour_##name),DetourMode_x64); \
        Detour_DetourFunction(&(Detour_##name),(uint64_t)name,(void*)(&(name##_hook))); } while(0)
    CT_VHOOK(sceVideoOutRegisterBuffers);
    CT_VHOOK(sceVideoOutSubmitFlip);
    CT_VHOOK(sceVideoOutClose);
    #undef CT_VHOOK
#endif
    atomic_store(&running,1);
    OrbisPthread thread, dthread;
    scePthreadCreate(&thread,NULL,(void*)worker,NULL,"cybertime");
    scePthreadCreate(&dthread,NULL,(void*)draw_thread,NULL,"cybertime_draw");
    return 0;
}
attr_public int32_t plugin_unload(int32_t argc,const char *argv[]){
    (void)argc;(void)argv;
    atomic_store(&running,0);
    atomic_store(&panel_on,0);
    atomic_store(&enabled,0);
#if CT_VIDEO_HOOKS
    UNHOOK(sceVideoOutClose);
    UNHOOK(sceVideoOutSubmitFlip);
    UNHOOK(sceVideoOutRegisterBuffers);
#endif
    /* Only restore the pad functions if they are currently patched (lock was ON). The hooks are installed
       dynamically, so unhooking an uninstalled detour would touch a stale stub. */
    if(atomic_load(&pad_hook_on)){
        UNHOOK(scePadReadState);
#if CT_HOOK_PADREAD
        UNHOOK(scePadRead);
#endif
        atomic_store(&pad_hook_on,0);
    }
    return 0;
}
attr_module_hidden int32_t module_start(int64_t argc,const void *args){(void)argc;(void)args;return 0;}
attr_module_hidden int32_t module_stop(int64_t argc,const void *args){(void)argc;(void)args;return 0;}
