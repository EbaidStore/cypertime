#if !defined(CYBERTIME_PS4) && !defined(CYBERTIME_PS5)
#define _POSIX_C_SOURCE 200809L
#endif
#include "core.h"
#include "json.h"
#include "http.h"
#include "gate.h"
#include "input_gate.h"
#include "controller_status.h"
#include "freeze.h"
#include <arpa/inet.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <dirent.h>
#include <sys/file.h>
#include <fcntl.h>
#include <unistd.h>
#include <poll.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <ctype.h>
#include <errno.h>
#include <inttypes.h>
const char *ct_platform(void);
int ct_notify(const char *);
#define VERSION "cybertime-0.7.1"
typedef struct {char token[65],name[96],url[128];int enabled,interval;} Config;
static Config cfg;
static CtTimer timer;
static int port=34288,lan=0,loopback=1,notification_result=-1;
static int64_t next_beat=0;
static const char *config_path="lan.json";
static volatile sig_atomic_t done=0;
static CtGate gate;
static char overlay_path[CT_GATE_PATH],alive_path[CT_GATE_PATH],state_base[CT_GATE_PATH];
static char gate_path[CT_GATE_PATH],gate_ack_path[CT_GATE_PATH],input_arm_path[CT_GATE_PATH],input_ack_path[CT_GATE_PATH],pads_path[CT_GATE_PATH];
/* PS4: once paired, every game is locked unless the shop has opened time. Lab builds keep the manual marker. */
#if defined(CYBERTIME_PS4) || defined(CYBERTIME_PS5)
#define CYBERTIME_CONSOLE 1
#endif
static void sync_arm(void){
#ifdef CYBERTIME_CONSOLE
    if(cfg.enabled)ct_input_arm_write(input_arm_path);else remove(input_arm_path);
#endif
}
static int64_t next_lock_notice=0;
static int gate_ok=0;
static int64_t gate_next=0;
/* Enforce on a cooperating test game only. Never signal arbitrary OS processes. */
static int publish_gate(int64_t now,int force){
    if(now<0)return 0;
    int allow=!done&&timer.state==CT_RUNNING&&timer.end_ms>now&&timer.lease_end_ms>now;
    if(gate.revision==0||gate.allow!=allow){
        gate.revision++;gate.allow=allow;force=1;
    }
    if(!force&&!allow&&gate_ok)return 1;
    if(!force&&now<gate_next&&gate_ok)return 1;
    if(!force&&!gate_ok&&now<gate_next)return 0;
    gate.until_ms=0;
    if(allow){
        gate.until_ms=now+5000;
        if(timer.end_ms<gate.until_ms)gate.until_ms=timer.end_ms;
        if(timer.lease_end_ms<gate.until_ms)gate.until_ms=timer.lease_end_ms;
    }
    gate_ok=ct_gate_write(gate_path,&gate);
    gate_next=now+1000;
    return gate_ok;
}
static void stop_signal(int s){(void)s;done=1;}
static void note(const char *msg){notification_result=ct_notify(msg);}
static int token_valid(const char *s){if(!s||strlen(s)!=64)return 0;for(int i=0;i<64;i++)if(!isxdigit((unsigned char)s[i]))return 0;return 1;}
static int name_valid(const char *s){if(!s||!*s||strlen(s)>=sizeof cfg.name)return 0;for(;*s;s++)if((unsigned char)*s<32||*s==127)return 0;return 1;}
static int random_token(char *s){
    unsigned char r[32];int fd=open("/dev/urandom",O_RDONLY);if(fd<0)return 0;
    size_t pos=0;while(pos<sizeof r){ssize_t n=read(fd,r+pos,sizeof r-pos);if(n<0&&errno==EINTR)continue;if(n<=0){close(fd);return 0;}pos+=(size_t)n;}close(fd);
    for(size_t i=0;i<sizeof r;i++)snprintf(s+2*i,3,"%02x",r[i]);
    return 1;
}
static int save(const Config *c){
    char name[600],url[600],tmp[1024];
    if(!json_quote(name,sizeof name,c->name)||!json_quote(url,sizeof url,c->url))return 0;
    int n=snprintf(tmp,sizeof tmp,"%s.tmp.XXXXXX",config_path);if(n<0||(size_t)n>=sizeof tmp)return 0;
    int fd=mkstemp(tmp);if(fd<0)return 0;
    FILE *f=fdopen(fd,"w");if(!f){close(fd);unlink(tmp);return 0;}
    int ok=fprintf(f,"{\"token\":\"%s\",\"name\":%s,\"agentUrl\":%s,\"enabled\":%s,\"intervalMs\":%d}\n",c->token,name,url,c->enabled?"true":"false",c->interval)>0;
    if(fflush(f)||fsync(fd))ok=0;
    if(fclose(f))ok=0;
    if(ok&&!rename(tmp,config_path))return 1;
    unlink(tmp);return 0;
}
static int load(void){
    FILE *f=fopen(config_path,"r");if(!f){
        if(errno!=ENOENT)return 0;
        strcpy(cfg.name,"CyberTime-PS4");cfg.interval=5000;
        return random_token(cfg.token)&&save(&cfg);
    }
    char raw[4097];size_t n=fread(raw,1,4096,f);int bad=ferror(f)||!feof(f)||memchr(raw,0,n);fclose(f);if(bad)return 0;raw[n]=0;
    CtJson j;if(!json_parse(raw,&j))return 0;
    const char *token=json_get(&j,"token",'s'),*name=json_get(&j,"name",'s'),*url=json_get(&j,"agentUrl",'s');
    int interval=json_int(&j,"intervalMs",5000),enabled=json_bool(&j,"enabled",0);
    struct sockaddr_in a;
    if(!token_valid(token)||!name_valid(name)||!url||strlen(url)>=sizeof cfg.url||interval<1000||interval>60000||(enabled&&!ct_agent_addr(url,&a,loopback)))return 0;
    strcpy(cfg.token,token);strcpy(cfg.name,name);strcpy(cfg.url,url);cfg.interval=interval;cfg.enabled=enabled;
    return 1;
}
static void lock_notice(int64_t now){
    CtGateAck a={0};
    if(gate.allow||!ct_input_armed(input_arm_path)||!gate_ok||
       !ct_gate_ack_read(input_ack_path,&a)||!a.ticks||!ct_gate_ack_matches(&gate,&a,now)){
        next_lock_notice=0;return;
    }
    if(now<next_lock_notice)return;
    note(timer.state==CT_PAUSED?"سيبر تايم: الوقت متوقف - توجّه إلى الكاشير":"سيبر تايم: لا يوجد وقت - توجّه إلى الكاشير");
    next_lock_notice=now+30000;
}
/* ---- No time = no play ----
   PS4 with the GoldHEN plugin loaded in the game: the controller is locked inside the game and the
   bill is drawn over it. Any game where the plugin is not running (plugins disabled, game started
   before install, PS5, unknown game) is frozen instead (SIGSTOP), and resumed when time is opened. */
static int games_running=0,games_frozen=0,plugin_live=0,plugin_ini=0,plugin_file=0,plugin_loader_on=0;
static uint64_t freeze_ticks=0;
static int64_t enforce_next=0;
static struct {int pid;int64_t first;} seen[CT_GAMES_MAX];
#if defined(CYBERTIME_PS4)
#define CT_PLUGIN_GRACE_MS 12000
#else
#define CT_PLUGIN_GRACE_MS 0
#endif
/* "CTA1 <pid> <ms>" written by the plugin from inside the game every second. */
/* Last line the plugin wrote to its log (diagnostics for the cashier's "device check"). */
static void plugin_log_tail(char *out,size_t cap){
    out[0]=0;char path[CT_GATE_PATH+8];snprintf(path,sizeof path,"%s",alive_path);
    char *dot=strrchr(path,'/');if(!dot)return;snprintf(dot+1,sizeof path-(size_t)(dot+1-path),"plugin.log");
#ifndef CYBERTIME_CONSOLE
    snprintf(path,sizeof path,"%s.plugin.log",config_path);
#endif
    FILE *f=fopen(path,"r");if(!f)return;
    char line[256],last[256];last[0]=0;
    while(fgets(line,sizeof line,f))if(line[0]&&line[0]!='\n')snprintf(last,sizeof last,"%s",line);
    fclose(f);
    size_t n=0;for(char *c=last;*c&&n+1<cap;c++){unsigned char u=(unsigned char)*c;if(u<32||u=='"'||u=='\\')continue;out[n++]=*c;}
    out[n]=0;
}
/* What GoldHEN will read: plugins.ini (one line, "|" for newlines) and the files in its plugins folder. */
static void gh_diag(char *ini_out,size_t ini_cap,char *dir_out,size_t dir_cap){
    ini_out[0]=dir_out[0]=0;
#ifdef CYBERTIME_CONSOLE
    char raw[600];size_t n=0;FILE *f=fopen("/data/GoldHEN/plugins.ini","rb");
    if(f){n=fread(raw,1,sizeof raw-1,f);fclose(f);}raw[n]=0;
    size_t w=0;for(size_t i=0;i<n&&w+2<ini_cap;i++){unsigned char c=(unsigned char)raw[i];
        if(c=='\n'){ini_out[w++]=' ';ini_out[w++]='|';if(w+1<ini_cap)ini_out[w++]=' ';}
        else if(c>=32&&c!='"'&&c!='\\')ini_out[w++]=(char)c;}
    ini_out[w]=0;if(!f)snprintf(ini_out,ini_cap,"(plugins.ini not found)");
    DIR *d=opendir("/data/GoldHEN/plugins");
    if(!d){snprintf(dir_out,dir_cap,"(no /data/GoldHEN/plugins folder)");return;}
    struct dirent *e;size_t at=0;
    while((e=readdir(d))){if(e->d_name[0]=='.')continue;
        int k=snprintf(dir_out+at,dir_cap-at,"%s%s",at?", ":"",e->d_name);if(k<0||(size_t)k>=dir_cap-at)break;at+=(size_t)k;}
    closedir(d);
#else
    (void)ini_cap;(void)dir_cap;
#endif
}
/* "real": the payload sees the console's real file system; "sandboxed": it sees an isolated copy, so
   what it writes under /data never reaches GoldHEN (checked without any kernel access). */
static const char *fs_view(void){
#ifdef CYBERTIME_CONSOLE
    struct stat a,b;
    int sys=stat("/system",&a)==0,sb=stat("/mnt/sandbox",&b)==0;
    return sys&&sb?"real":"sandboxed";
#else
    return "lab";
#endif
}
static int test_loaded(void){
#ifdef CYBERTIME_CONSOLE
    struct stat st;return stat("/data/cybertime/test-plugin-loaded",&st)==0;
#else
    return 0;
#endif
}
static int plugin_pid(int64_t now){
    char b[96];FILE *f=fopen(alive_path,"r");if(!f)return -1;
    size_t n=fread(b,1,sizeof b-1,f);fclose(f);b[n]=0;
    int pid=0;long long at=0;
    if(sscanf(b,"CTA1 %d %lld",&pid,&at)!=2||pid<=0)return -1;
    if(now-at>5000||at-now>5000)return -1;
    return pid;
}
static int64_t first_seen(int pid,int64_t now){
    for(int i=0;i<CT_GAMES_MAX;i++)if(seen[i].pid==pid)return seen[i].first;
    int slot=0;for(int i=1;i<CT_GAMES_MAX;i++)if(seen[i].first<seen[slot].first)slot=i;
    seen[slot].pid=pid;seen[slot].first=now;return now;
}
static void enforce(int64_t now,int force){
    if(!force&&now<enforce_next)return;
    enforce_next=now+400;
    int lock=cfg.enabled&&!gate.allow;
    CtGame g[CT_GAMES_MAX];int n=ct_games_list(g,CT_GAMES_MAX);if(n<0)return;
    int live=plugin_pid(now),frozen=0,ok=1;
    plugin_live=0;
    for(int i=0;i<n;i++){
        int64_t since=first_seen(g[i].pid,now);
        int hooked=live==g[i].pid;
        if(hooked)plugin_live=1;
#ifdef CYBERTIME_PS4
        /* PS4: never freeze. A stopped PS4 game does not reliably come back after SIGCONT, so the lock is
           only the plugin (controller + panel). Any game frozen by an older version is resumed here. */
        (void)since;int freeze=0;
#else
        int freeze=lock&&!hooked&&now-since>=(plugin_ini?CT_PLUGIN_GRACE_MS:0);
#endif
        if(freeze&&!g[i].stopped&&!ct_game_signal(g[i].pid,1))ok=0;
        if(!freeze&&g[i].stopped&&!ct_game_signal(g[i].pid,0))ok=0;
        if(freeze)frozen++;
    }
    games_running=n;games_frozen=frozen;
    /* The plugin acknowledges its own lock; the payload acknowledges the freeze when it did it. */
#ifdef CYBERTIME_CONSOLE
    int own_ack=1;
#else
    int own_ack=getenv("CT_FAKE_GAMES")!=NULL; /* lab: the input probe acknowledges by itself */
#endif
    if(ok&&!plugin_live&&own_ack){
        freeze_ticks++;
        CtGateAck a={0};memcpy(a.boot,gate.boot,sizeof a.boot);a.revision=gate.revision;a.applied_allow=!lock;a.observed_ms=now;a.ticks=freeze_ticks;
        ct_gate_ack_write(input_ack_path,&a);
    }
}
#ifdef CYBERTIME_PS4_EMBED
#include "prx_blob.h"
#define CT_PLUGIN_PATH "/data/GoldHEN/plugins/cybertime_input.prx"
#define CT_PLUGINS_INI "/data/GoldHEN/plugins.ini"
#define CT_CONFIG_INI "/data/GoldHEN/config.ini"
static int write_all(const char *path,const unsigned char *data,size_t n){
    char tmp[300];snprintf(tmp,sizeof tmp,"%s.cttmp",path);
    FILE *f=fopen(tmp,"wb");if(!f)return 0;
    int ok=fwrite(data,1,n,f)==n;if(fclose(f))ok=0;
    if(ok&&!rename(tmp,path)){chmod(path,0666);return 1;}
    remove(tmp);return 0;
}
/* Copies a bundled plugin into GoldHEN (if different). Returns 1 when written, 0 when already same, -1 on error. */
static int put_plugin(const char *path,const unsigned char *data,size_t size){
    static unsigned char cur[256*1024];
    FILE *f=fopen(path,"rb");
    if(f){size_t n=fread(cur,1,sizeof cur,f);fclose(f);if(n==size&&!memcmp(cur,data,n))return 0;}
    return write_all(path,data,size)?1:-1;
}
/* GoldHEN only loads plugins.ini when its Plugin Loader is on in config.ini. Force it on, whatever
   the on-screen toggle says. Returns 1 when the file changed. */
static int enable_loader(void){
    static char cfg[65536],out[65536+64];size_t n=0;
    FILE *f=fopen(CT_CONFIG_INI,"rb");if(f){n=fread(cfg,1,sizeof cfg-1,f);fclose(f);}cfg[n]=0;
    char *e=strstr(cfg,"PluginLoader_Enabled");
    if(e){
        char *v=e+20;while(*v==' '||*v=='='||*v=='\t')v++;
        if(*v=='1')return 0;            /* already enabled */
        if(*v)*v='1';                   /* flip 0 -> 1 in place */
        return write_all(CT_CONFIG_INI,(const unsigned char*)cfg,strlen(cfg))?1:-1;
    }
    char *sec=strstr(cfg,"[PluginLoader]");
    if(sec){
        char *eol=strchr(sec,'\n');size_t at=eol?(size_t)(eol-cfg)+1:n;
        int k=snprintf(out,sizeof out,"%.*s%sPluginLoader_Enabled = 1\n%s",(int)at,cfg,eol?"":"\n",cfg+at);
        if(k<0||(size_t)k>=sizeof out)return -1;
    }else{
        int k=snprintf(out,sizeof out,"%s%s[PluginLoader]\nPluginLoader_Enabled = 1\n",cfg,n&&cfg[n-1]!='\n'?"\n\n":"\n");
        if(k<0||(size_t)k>=sizeof out)return -1;
    }
    return write_all(CT_CONFIG_INI,(const unsigned char*)out,strlen(out))?1:-1;
}
/* Installs the CyberTime plugin and a tiny test plugin (official GoldHEN template, it only shows a
   notification and leaves /data/cybertime/test-plugin-loaded) and enables both for every game.
   Returns 1 when something changed (a game that is already running needs a restart to load it). */
static int install_plugin(void){
    mkdir("/data/GoldHEN",0777);mkdir("/data/GoldHEN/plugins",0777);
    int a=put_plugin(CT_PLUGIN_PATH,cybertime_input_prx,sizeof cybertime_input_prx);
    chmod(CT_PLUGIN_PATH,0777); /* GoldHEN only loads an executable (0777) plugin; FTP uploads it 0666 */
    plugin_file=a>=0;
    /* plugins.ini is owned solely by the server (clean canonical writer over FTP). The payload only
       guarantees the plugin file is present and the loader is enabled, so there is never a second
       writer scrambling the ini. plugin_ini reflects what the server already registered. */
    { static char ini[65536];size_t n=0;FILE*f=fopen(CT_PLUGINS_INI,"rb");
      if(f){n=fread(ini,1,sizeof ini-1,f);fclose(f);}ini[n]=0;
      plugin_ini=strstr(ini,"cybertime_input.prx")!=NULL; }
    int g=enable_loader();
    plugin_loader_on=g>=0;
    return a==1||g==1;
}
#endif
static int overlay_rev=-1;
static int status_json(char *out,size_t cap,int64_t now){
    char name[600];if(!json_quote(name,sizeof name,cfg.name))return 0;
    CtGateAck ack={0},input={0};
    int ack_ok=gate_ok&&ct_gate_ack_read(gate_ack_path,&ack)&&ct_gate_ack_matches(&gate,&ack,now);
    int armed=ct_input_armed(input_arm_path);
    int input_ok=armed&&gate_ok&&ct_gate_ack_read(input_ack_path,&input)&&input.ticks>0&&ct_gate_ack_matches(&gate,&input,now);
    int ps4=!strcmp(ct_platform(),"ps4")||!strcmp(ct_platform(),"ps5");
    const char *lock_source=plugin_live?(!strcmp(ct_platform(),"ps4")?"ps4-hook":"linux-test"):
        !strcmp(ct_platform(),"ps5")?"ps5-freeze":!strcmp(ct_platform(),"ps4")?"ps4-freeze":"linux-freeze";
    int pads=ct_pads_read(pads_path,now,4000);
    int multi_ready=0;
#ifdef CYBERTIME_PS4
    if(plugin_live) multi_ready=ct_multi_ready("/data/cybertime/heartbeat",pads,now);
    else pads=-1;
#endif
    char plog[160];plugin_log_tail(plog,sizeof plog);
    char gini[520],gdir[300];gh_diag(gini,sizeof gini,gdir,sizeof gdir);
    char probe[120],input_state[320],controllers[16];
    if(pads>=0)snprintf(controllers,sizeof controllers,"%d",pads);else snprintf(controllers,sizeof controllers,"null");
    if(ack_ok)snprintf(probe,sizeof probe,"{\"acknowledged\":true,\"applied\":\"%s\",\"ticks\":%" PRIu64 "}",ack.applied_allow?"playing":"frozen",ack.ticks);
    else snprintf(probe,sizeof probe,"{\"acknowledged\":false,\"applied\":\"unknown\",\"ticks\":null}");
    snprintf(input_state,sizeof input_state,"{\"requested\":\"%s\",\"armed\":%s,\"acknowledged\":%s,\"applied\":\"%s\",\"source\":\"%s\",\"samples\":%" PRIu64 "}",gate.allow?"unlocked":"locked",armed?"true":"false",input_ok?"true":"false",!armed?"unarmed":input_ok?(input.applied_allow?"unlocked":"locked"):"unknown",input_ok?lock_source:"none",input_ok?input.ticks:0);
    int n=snprintf(out,cap,"{\"ok\":true,\"service\":\"playtime-guard\",\"proto\":1,\"version\":\"%s\",\"platform\":\"%s\",\"deviceName\":%s,\"state\":\"%s\",\"remainingSeconds\":%" PRId64 ",\"lockInput\":%s,\"capabilities\":{\"timer\":true,\"inputGate\":true,\"inputLock\":%s,\"gameFreeze\":%s,\"persistentOverlay\":%s,\"disconnectController\":false,\"powerControl\":false,\"inGameOnly\":false,\"notification\":%s,\"hardwareVerified\":false},\"inputGate\":%s,\"gameGate\":{\"requested\":\"%s\",\"published\":%s,\"probe\":%s},\"notificationResult\":%s,\"controllers\":%s,\"multiReady\":%s,\"enforcement\":{\"games\":%d,\"frozen\":%d,\"plugin\":{\"installed\":%s,\"enabled\":%s,\"loader\":%s,\"live\":%s},\"overlayRev\":%d,\"pluginLog\":\"%s\",\"testPlugin\":%s,\"goldhenIni\":\"%s\",\"goldhenPlugins\":\"%s\",\"fsView\":\"%s\"}}",VERSION,ct_platform(),name,ct_state(&timer),(ct_remaining(&timer,now)+999)/1000,ps4&&input_ok&&!input.applied_allow?"true":"false",ps4&&input_ok?"true":"false",ps4?"true":"false",plugin_live?"true":"false",ps4?"true":"false",input_state,gate.allow?"playing":"frozen",gate_ok?"true":"false",probe,notification_result<0?"null":notification_result?"true":"false",controllers,multi_ready?"true":"false",
        games_running,games_frozen,plugin_file?"true":"false",plugin_ini?"true":"false",plugin_loader_on?"true":"false",plugin_live?"true":"false",overlay_rev,plog,test_loaded()?"true":"false",gini,gdir,fs_view());
    return n>=0&&(size_t)n<cap;
}
static void err(int fd,int code,const char *reason){char out[256];snprintf(out,sizeof out,"{\"ok\":false,\"error\":\"%s\"}",reason);ct_reply(fd,code,out);}
static int authorized(const char *auth){
    char expected[80];snprintf(expected,sizeof expected,"Bearer %s",cfg.token);
    size_t n=strlen(expected);if(strlen(auth)!=n)return 0;unsigned diff=0;
    for(size_t i=0;i<n;i++)diff|=(unsigned char)auth[i]^(unsigned char)expected[i];
    return diff==0;
}
static void handle(int fd){
    CtHttp h;if(!ct_read_http(fd,&h,800)){err(fd,400,"Malformed or oversized HTTP");return;}
    char method[8],path[128],ver[16],extra;
    if(sscanf(h.first,"%7s %127s %15s %c",method,path,ver,&extra)!=3||(strcmp(ver,"HTTP/1.1")&&strcmp(ver,"HTTP/1.0"))){err(fd,400,"Invalid request");return;}
    int64_t now=ct_now();ct_tick(&timer,now,note);publish_gate(now,0);
    if(!strcmp(method,"GET")&&!strcmp(path,"/api/health")){
        char out[256];snprintf(out,sizeof out,"{\"ok\":true,\"service\":\"playtime-guard\",\"proto\":1,\"version\":\"%s\",\"platform\":\"%s\"}",VERSION,ct_platform());ct_reply(fd,200,out);return;}
    if(!authorized(h.auth)){err(fd,401,"Token required");return;}
    if(!strcmp(method,"GET")&&!strcmp(path,"/api/status")){
        char out[4000];if(status_json(out,sizeof out,now))ct_reply(fd,200,out);else err(fd,500,"Status encoding failed");return;}
    if(strcmp(method,"POST")){err(fd,404,"Unknown endpoint");return;}
    CtJson j;if(!json_parse(h.body,&j)){err(fd,400,"Expected flat JSON object");return;}
    int result=0;
    if(!strcmp(path,"/api/session/start")){
        const char *mode=json_get(&j,"mode",'s'),*scope=json_get(&j,"scope",'s');
        if(!mode||strcmp(mode,"session")||!scope||strcmp(scope,"session")){err(fd,501,"Only session elapsed-time mode is supported");return;}
        if(!cfg.enabled){err(fd,409,"Pair agent before starting");return;}
        result=ct_start(&timer,now,json_int(&j,"minutes",-1),json_int(&j,"leaseSeconds",-1),note);
    }else if(!strcmp(path,"/api/session/extend"))result=ct_extend(&timer,now,json_int(&j,"minutes",-1),note);
    else if(!strcmp(path,"/api/session/pause"))result=ct_pause(&timer,now,note);
    else if(!strcmp(path,"/api/session/resume"))result=ct_resume(&timer,now,note);
    else if(!strcmp(path,"/api/session/stop")){
        const char *action=json_get(&j,"powerAction",'s');
        if(!action||strcmp(action,"none")){err(fd,501,"Power control is not supported; select none");return;}
        ct_stop(&timer,note);result=1;
    }else if(!strcmp(path,"/api/notification/test")){note("سيبر تايم: اختبار الاتصال");result=notification_result;if(!result){err(fd,500,"Notification service rejected request");return;}}
    else if(!strcmp(path,"/api/notify")){
        /* Shop messages on the TV: the invoice when the session closes, warnings, "go to cashier". */
        const char *text=json_get(&j,"text",'s');
        if(!text||!*text||strlen(text)>480){err(fd,400,"text 1-480 bytes required");return;}
        for(const char *c=text;*c;c++)if((unsigned char)*c<32&&*c!='\n'){err(fd,400,"control characters not allowed");return;}
        char msg[520];snprintf(msg,sizeof msg,"%s",text);note(msg);result=notification_result;
        if(!result){err(fd,500,"Notification service rejected request");return;}
    }
    else if(!strcmp(path,"/api/shutdown")){
        /* Upgrade path: the server (or a newer payload) asks this one to exit so the new one can start.
           Exiting always resumes any frozen game first. */
        ct_reply(fd,200,"{\"ok\":true,\"shuttingDown\":true}");done=1;return;
    }
    else if(!strcmp(path,"/api/lock")){err(fd,501,"Input lock follows the session; use start/stop");return;}
    else if(!strcmp(path,"/api/lease"))result=ct_lease(&timer,now,json_int(&j,"seconds",-1));
    else if(!strcmp(path,"/api/device")){
        const char *name=json_get(&j,"name",'s');
        if(!name_valid(name)||timer.state!=CT_IDLE){err(fd,409,"Invalid name or active session");return;}
        Config c=cfg;strcpy(c.name,name);if(!save(&c)){err(fd,500,"Config save failed");return;}cfg=c;result=1;
    }else if(!strcmp(path,"/api/agent")){
        int enabled=json_bool(&j,"enabled",-1),interval=json_int(&j,"intervalMs",cfg.interval);
        const char *url=json_get(&j,"url",'s');struct sockaddr_in a;
        if(enabled<0||!url||strlen(url)>=sizeof cfg.url||interval<1000||interval>60000||(enabled&&!ct_agent_addr(url,&a,loopback))||(!enabled&&*url)){err(fd,400,"Expected private LAN agent URL and interval 1000-60000");return;}
        if(timer.state!=CT_IDLE||timer.pending_event){err(fd,409,"Session active or event pending");return;}
        Config c=cfg;c.enabled=enabled;c.interval=interval;strcpy(c.url,url);
        if(!save(&c)){err(fd,500,"Config save failed");return;}cfg=c;sync_arm();next_beat=now+1000;result=1;
    }else{err(fd,404,"Unknown endpoint");return;}
    if(result){
        int64_t updated=ct_now();ct_tick(&timer,updated,note);publish_gate(updated,1);enforce(updated,1);
        ct_reply(fd,200,gate_ok?"{\"ok\":true,\"gameGatePublished\":true}":"{\"ok\":true,\"gameGatePublished\":false}");
    }else err(fd,409,"Invalid command arguments or timer state");
}
static void heartbeat(void){
    if(!cfg.enabled)return;
    char status[4000],body[4800];int64_t now=ct_now();
    if(!status_json(status,sizeof status,now))return;
    if(timer.pending_event)snprintf(body,sizeof body,"{\"status\":%s,\"events\":[{\"type\":\"%s\",\"detail\":\"CyberTime local timer\"}]}",status,timer.pending_event);
    else snprintf(body,sizeof body,"{\"status\":%s,\"events\":[]}",status);
    CtHttp response;CtJson j;
    if(ct_callback(cfg.url,cfg.token,body,loopback,&response)&&json_parse(response.body,&j)&&json_bool(&j,"ok",0)&&!json_bool(&j,"dormant",0)){
        timer.pending_event=NULL;int lease=json_int(&j,"leaseSeconds",0),interval=json_int(&j,"intervalMs",cfg.interval);
        ct_tick(&timer,ct_now(),note);
        if(lease>0)ct_lease(&timer,ct_now(),lease);
        if(interval>=1000&&interval<=60000)cfg.interval=interval;
#ifndef CYBERTIME_PS5
        /* The TV panel (bill / no time) changed on the server: fetch the new picture for the plugin. */
        int rev=json_int(&j,"overlayRev",-1);
        if(rev>=0&&rev!=overlay_rev){
            if(rev==0){remove(overlay_path);overlay_rev=0;}
            else{int code=ct_fetch_overlay(cfg.url,cfg.token,overlay_path,loopback);if(code==200||code==204)overlay_rev=rev;}
        }
#endif
    }
    next_beat=ct_now()+cfg.interval;
}
static void announce(int fd){
    char name[600],body[900];if(!json_quote(name,sizeof name,cfg.name))return;
    int n=snprintf(body,sizeof body,"{\"service\":\"playtime-guard\",\"name\":%s,\"port\":%d,\"version\":\"%s\",\"platform\":\"%s\"}",name,port,VERSION,ct_platform());
    if(n<=0||(size_t)n>=sizeof body)return;
    struct sockaddr_in a;memset(&a,0,sizeof a);a.sin_family=AF_INET;a.sin_port=htons(34290);a.sin_addr.s_addr=htonl(INADDR_BROADCAST);
    sendto(fd,body,(size_t)n,0,(struct sockaddr*)&a,sizeof a);
}
int main(int argc,char **argv){
#ifdef CYBERTIME_CONSOLE
    (void)argc;(void)argv;config_path="/data/playtime-guard/lan.json";lan=1;loopback=0;mkdir("/data/playtime-guard",0700);
    /* Shared with the game-side plugin (different user): nothing secret, world readable. */
    mkdir("/data/cybertime",0777);chmod("/data/cybertime",0777);
    snprintf(state_base,sizeof state_base,"/data/cybertime/gate");
    snprintf(overlay_path,sizeof overlay_path,"/data/cybertime/overlay.bin");
    snprintf(alive_path,sizeof alive_path,"/data/cybertime/plugin-alive");
#else
    for(int i=1;i<argc;i++){
        if(!strcmp(argv[i],"--config")&&i+1<argc)config_path=argv[++i];
        else if(!strcmp(argv[i],"--port")&&i+1<argc){char *end;long p=strtol(argv[++i],&end,10);if(*end||p<1024||p>65535)return 2;port=(int)p;}
        else if(!strcmp(argv[i],"--lan"))lan=1;
        else{fprintf(stderr,"Usage: %s [--config PATH] [--port PORT] [--lan]\n",argv[0]);return 2;}
    }
#endif
#ifndef CYBERTIME_CONSOLE
    snprintf(state_base,sizeof state_base,"%s",config_path);
    snprintf(overlay_path,sizeof overlay_path,"%s.overlay",config_path);
    snprintf(alive_path,sizeof alive_path,"%s.plugin-alive",config_path);
    plugin_ini=getenv("CT_FAKE_PLUGIN_INI")!=NULL;
#endif
    umask(077);signal(SIGPIPE,SIG_IGN);signal(SIGINT,stop_signal);signal(SIGTERM,stop_signal);
    /* Prevent two processes sharing the pairing identity. */
    char lockpath[1024];int k=snprintf(lockpath,sizeof lockpath,"%s.lock",config_path);
    if(k<0||(size_t)k>=sizeof lockpath)return 2;
    int guard=open(lockpath,O_CREAT|O_RDWR,0600);
    if(guard>=0&&flock(guard,LOCK_EX|LOCK_NB)){
        /* An older copy is still running (e.g. payload sent again without a reboot): ask it to exit. */
        if(load()){
            char req[512];int n=snprintf(req,sizeof req,"POST /api/shutdown HTTP/1.1\r\nHost: 127.0.0.1\r\nAuthorization: Bearer %s\r\nContent-Type: application/json\r\nContent-Length: 2\r\nConnection: close\r\n\r\n{}",cfg.token);
            int c=socket(AF_INET,SOCK_STREAM,0);
            struct sockaddr_in o;memset(&o,0,sizeof o);o.sin_family=AF_INET;o.sin_port=htons((uint16_t)port);o.sin_addr.s_addr=htonl(INADDR_LOOPBACK);
            if(c>=0&&n>0&&!connect(c,(struct sockaddr*)&o,sizeof o)){(void)!write(c,req,(size_t)n);char sink[256];(void)!read(c,sink,sizeof sink);}
            if(c>=0)close(c);
        }
        for(int i=0;i<40&&flock(guard,LOCK_EX|LOCK_NB);i++)poll(NULL,0,100);
    }
    if(guard<0||flock(guard,LOCK_EX|LOCK_NB)){fprintf(stderr,"Another instance or inaccessible config\n");return 1;}
    if(!load()){fprintf(stderr,"Cannot initialize pairing config (not overwritten)\n");return 1;}
    if(!random_token(gate.boot)||!ct_gate_paths(state_base,gate_path,sizeof gate_path,gate_ack_path,sizeof gate_ack_path)||!ct_input_paths(state_base,input_arm_path,sizeof input_arm_path,input_ack_path,sizeof input_ack_path)||!ct_pads_path(state_base,pads_path,sizeof pads_path)||!publish_gate(ct_now(),1)){
        fprintf(stderr,"Cannot initialize cooperative gate; no play authorization issued\n");return 1;
    }
    sync_arm();
    int fd=socket(AF_INET,SOCK_STREAM,0);if(fd<0)return 1;
    int one=1;setsockopt(fd,SOL_SOCKET,SO_REUSEADDR,&one,sizeof one);
    struct sockaddr_in a;memset(&a,0,sizeof a);a.sin_family=AF_INET;a.sin_port=htons((uint16_t)port);a.sin_addr.s_addr=htonl(lan?INADDR_ANY:INADDR_LOOPBACK);
    if(!ct_nonblock(fd)||bind(fd,(struct sockaddr*)&a,sizeof a)||listen(fd,8)){perror("listen");return 1;}
    int udp=-1;if(lan){udp=socket(AF_INET,SOCK_DGRAM,0);if(udp>=0){setsockopt(udp,SOL_SOCKET,SO_BROADCAST,&one,sizeof one);ct_nonblock(udp);}}
    fprintf(stdout,"CyberTime %s on %s:%d (%s). Config stored locally; token not logged.\n",VERSION,lan?"LAN":"127.0.0.1",port,ct_platform());fflush(stdout);
#ifdef CYBERTIME_PS4_EMBED
    int fresh_install=install_plugin();
    { CtGame g[CT_GAMES_MAX]; int running=ct_games_list(g,CT_GAMES_MAX);
      note(fresh_install&&running>0?"سيبر تايم: اقفل اللعبة وافتحها تاني عشان الحماية تشتغل":"سيبر تايم: الجهاز متصل بالكاشير"); }
#else
    note("سيبر تايم: الجهاز متصل بالكاشير");
#endif
    int64_t next_announce=0;
#ifdef CYBERTIME_PS4
    int64_t next_chmod=0;
#endif
    while(!done){
        int64_t now=ct_now();ct_tick(&timer,now,note);publish_gate(now,0);lock_notice(now);
        enforce(now,0);
#ifdef CYBERTIME_PS4
        /* Keep the plugin executable (0777). The server re-uploads it 0666 over FTP and GoldHEN FTP can't
           chmod, so we fix it on-console here; GoldHEN loads it on the next game launch. */
        if(now>=next_chmod){chmod(CT_PLUGIN_PATH,0777);next_chmod=now+1000;}
#endif
        if(udp>=0&&now>=next_announce){announce(udp);next_announce=now+10000;}
        if(cfg.enabled&&now>=next_beat){heartbeat();now=ct_now();ct_tick(&timer,now,note);publish_gate(now,0);}
        struct pollfd poller={fd,POLLIN,0};
        if(poll(&poller,1,100)>0&&(poller.revents&POLLIN)){
            struct sockaddr_in peer;socklen_t size=sizeof peer;int client=accept(fd,(struct sockaddr*)&peer,&size);
            if(client>=0){if(ct_private(peer.sin_addr,loopback)&&ct_nonblock(client))handle(client);close(client);}
        }
    }
    done=1;publish_gate(ct_now(),1);
    { int g=0; ct_freeze_apply(0,&g); } /* never leave a game frozen when the payload exits */
    if(udp>=0)close(udp);
    close(fd);close(guard);return 0;
}
