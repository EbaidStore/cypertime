/* CyberTime Overlay Lab — standalone drawing experiment, separate from the lock plugin.
 * v0.6: flip-event driven (the competitor's method: "AddFlipEvent"). Instead of guessing the timing with a
 * polling loop, we block on the video-out FLIP EVENT and draw the panel into the just-shown buffer the
 * instant a flip happens. One draw per frame, at the precise moment, so the panel does not flicker. A
 * sceVideoOutSubmitFlip hook stays as a second path for games that present that way.
 */
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <stdlib.h>
#include <stdatomic.h>
#include <sys/stat.h>
#include <orbis/VideoOut.h>
#include <orbis/libkernel.h>
#include "plugin_common.h"
#include "tv_overlay.h"

attr_public const char *g_pluginName="CyberTimeOverlayLab";
attr_public const char *g_pluginDesc="Overlay bill panel over the game";
attr_public const char *g_pluginAuth="CyberTime";
attr_public uint32_t g_pluginVersion=0x00000007;

#define LAB_DIR   "/data/ctlab"
#define LAB_LOG   "/data/ctlab/lab.log"
#define LAB_CMD   "/data/ctlab/draw.cmd"
#define LAB_PANEL "/data/ctlab/panel.bin"
#define LAB_VER   "overlay-lab-0.7"

#define CT_MAX_BUFFERS 16
static struct { void *addr[CT_MAX_BUFFERS]; OrbisVideoOutBufferAttribute attr; int handle; } fb;
static atomic_int  fb_valid=0, num_buffers=0, want_draw=0;
static atomic_uint rb_after=0, sf_after=0, flips=0, drawn=0;
static atomic_int  running=0;
static int neo=0;
static CtImage panel;
static atomic_flag panel_lock=ATOMIC_FLAG_INIT;

HOOK_INIT(sceVideoOutRegisterBuffers);
HOOK_INIT(sceVideoOutSubmitFlip);

static void blit_into(int index){
    if(index<0||index>=CT_MAX_BUFFERS||!atomic_load(&fb_valid)||!fb.addr[index]) return;
    while(atomic_flag_test_and_set(&panel_lock)) ;
    if(panel.px){
        CtSurface s={ (uint8_t*)fb.addr[index], fb.attr.width, fb.attr.height,
            fb.attr.pixelPitch?fb.attr.pixelPitch:fb.attr.width, (uint32_t)fb.attr.format, fb.attr.tmode==0, neo };
        ct_blit(&s,&panel);
        atomic_fetch_add(&drawn,1);
    }
    atomic_flag_clear(&panel_lock);
}

int sceVideoOutRegisterBuffers_hook(int handle,int start,void * const *addrs,int num,const OrbisVideoOutBufferAttribute *attr){
    if(addrs&&attr&&start>=0){
        for(int i=0;i<num&&start+i<CT_MAX_BUFFERS;i++) fb.addr[start+i]=addrs[i];
        fb.attr=*attr; fb.handle=handle; atomic_store(&fb_valid,1);
        int top=start+num; if(top>CT_MAX_BUFFERS)top=CT_MAX_BUFFERS;
        if(top>atomic_load(&num_buffers)) atomic_store(&num_buffers,top);
    }
    int r=HOOK_CONTINUE(sceVideoOutRegisterBuffers,
        int (*)(int,int,void * const *,int,const OrbisVideoOutBufferAttribute*),
        handle,start,addrs,num,attr);
    atomic_fetch_add(&rb_after,1);
    return r;
}

int sceVideoOutSubmitFlip_hook(int handle,int index,unsigned int mode,int64_t arg){
    if(atomic_load(&want_draw)) blit_into(index);
    atomic_fetch_add(&sf_after,1);
    return HOOK_CONTINUE(sceVideoOutSubmitFlip,int (*)(int,int,unsigned int,int64_t),handle,index,mode,arg);
}

static void lab_log(const char *msg){
    FILE *f=fopen(LAB_LOG ".tmp","w");
    if(f){ fputs(msg,f); fclose(f); rename(LAB_LOG ".tmp",LAB_LOG); }
}
static void load_panel(void){
    FILE *f=fopen(LAB_PANEL,"rb"); if(!f) return;
    static uint8_t buf[1024*1024];
    size_t n=fread(buf,1,sizeof buf,f); fclose(f);
    CtImage tmp;
    if(ct_image_decode(buf,n,&tmp)){
        while(atomic_flag_test_and_set(&panel_lock)) ;
        CtImage old=panel; panel=tmp;
        atomic_flag_clear(&panel_lock);
        ct_image_free(&old);
    }
}

static void *worker(void *arg){
    (void)arg;
    neo=sceKernelIsNeoMode()?1:0;
    mkdir(LAB_DIR,0777);
    { FILE *v=fopen(LAB_DIR "/version","w"); if(v){fprintf(v,"%s\n",LAB_VER);fclose(v);} }
    NotifyStatic("cxml://psnotification/tex_icon_system","CyberTime Overlay Lab v0.7 loaded");
    load_panel();
    OrbisKernelEqueue eq=0; sceKernelCreateEqueue(&eq,"ctlab_flip");
    int flip_added=0; int want=0; unsigned tick=0; char logbuf[320];
    while(atomic_load(&running)){
        if(!flip_added && atomic_load(&fb_valid)){
            if(sceVideoOutAddFlipEvent(eq, fb.handle, 0)==0) flip_added=1;
        }
        /* Block until the next flip (or 100 ms), then draw the just-shown buffer immediately. */
        OrbisKernelEvent ev; int out=0; OrbisKernelUseconds to=100000;
        if(flip_added) sceKernelWaitEqueue(eq,&ev,1,&out,&to);
        else           sceKernelUsleep(10000);
        if(out>0) atomic_fetch_add(&flips,1);
        if(atomic_load(&want_draw) && atomic_load(&fb_valid)){
            OrbisVideoOutFlipStatus st; memset(&st,0,sizeof st);
            if(sceVideoOutGetFlipStatus(fb.handle,&st)==0 && st.currentBuffer>=0)
                blit_into(st.currentBuffer);
        }
        if((tick++ % 60)==0){
            /* Show the panel exactly when the server has the controller LOCKED. Read ps4lock.cmd
               ("seq locked mode secs flags"); field 2 is the lock flag. draw.cmd (if it holds 1) forces
               it on for manual testing. */
            int locked=0;
            { FILE *c=fopen("/data/cybertime/ps4lock.cmd","r");
              if(c){ char b[128]={0}; fread(b,1,sizeof b-1,c); fclose(c);
                     long long seq; int lk=0; if(sscanf(b,"%lld %d",&seq,&lk)>=2) locked=lk?1:0; } }
            { FILE *c=fopen(LAB_CMD,"r"); if(c){ char b[16]={0}; fread(b,1,sizeof b-1,c); fclose(c); if(b[0]=='1') locked=1; } }
            want=locked;
            atomic_store(&want_draw,want);
            load_panel();
            snprintf(logbuf,sizeof logbuf,
                "ver=%s rb=%u sf=%u flips=%u fb_valid=%d bufs=%d panel=%dx%d W=%u H=%u fmt=0x%x tmode=%d draws=%u cmd=%d\n",
                LAB_VER,atomic_load(&rb_after),atomic_load(&sf_after),atomic_load(&flips),atomic_load(&fb_valid),
                atomic_load(&num_buffers),panel.w,panel.h,fb.attr.width,fb.attr.height,(unsigned)fb.attr.format,fb.attr.tmode,
                atomic_load(&drawn),want);
            lab_log(logbuf);
        }
    }
    return NULL;
}

attr_public int32_t plugin_load(int32_t argc,const char *argv[]){
    (void)argc;(void)argv;
    Detour_Construct(&Detour_sceVideoOutRegisterBuffers, DetourMode_x64);
    Detour_DetourFunction(&Detour_sceVideoOutRegisterBuffers, (uint64_t)sceVideoOutRegisterBuffers, (void *)&sceVideoOutRegisterBuffers_hook);
    Detour_Construct(&Detour_sceVideoOutSubmitFlip, DetourMode_x64);
    Detour_DetourFunction(&Detour_sceVideoOutSubmitFlip, (uint64_t)sceVideoOutSubmitFlip, (void *)&sceVideoOutSubmitFlip_hook);
    atomic_store(&running,1);
    OrbisPthread th;
    scePthreadCreate(&th,NULL,(void*)worker,NULL,"ctlab");
    return 0;
}
attr_public int32_t plugin_unload(int32_t argc,const char *argv[]){
    (void)argc;(void)argv;
    atomic_store(&running,0);
    UNHOOK(sceVideoOutSubmitFlip);
    UNHOOK(sceVideoOutRegisterBuffers);
    return 0;
}
attr_module_hidden int32_t module_start(int64_t argc,const void *args){(void)argc;(void)args;return 0;}
attr_module_hidden int32_t module_stop(int64_t argc,const void *args){(void)argc;(void)args;return 0;}
