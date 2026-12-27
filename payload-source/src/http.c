#if !defined(CYBERTIME_PS4) && !defined(CYBERTIME_PS5)
#define _POSIX_C_SOURCE 200809L
#endif
#include "http.h"
#include <arpa/inet.h>
#include <sys/socket.h>
#include <sys/types.h>
#include <sys/stat.h>
#include <poll.h>
#include <fcntl.h>
#include <unistd.h>
#include <errno.h>
#include <time.h>
#include <string.h>
#include <strings.h>
#include <stdio.h>
#include <stdlib.h>
#include <ctype.h>
int64_t ct_now(void){struct timespec t;if(clock_gettime(CLOCK_MONOTONIC,&t))return 0;return t.tv_sec*1000LL+t.tv_nsec/1000000;}
int ct_private(struct in_addr a,int loop){uint32_t i=ntohl(a.s_addr);return (i>>24)==10||(i>>20)==0xac1||(i>>16)==0xc0a8||(loop&&(i>>24)==127);}
int ct_nonblock(int fd){int flags=fcntl(fd,F_GETFL,0);return flags>=0&&!fcntl(fd,F_SETFL,flags|O_NONBLOCK);}
static int ready(int fd,short ev,int64_t until){
    for(;;){int64_t ms=until-ct_now();if(ms<=0)return 0;struct pollfd p={fd,ev,0};int r=poll(&p,1,(int)ms);if(r<0&&errno==EINTR)continue;return r>0&&(p.revents&(ev|POLLHUP|POLLERR));}
}
int ct_write(int fd,const char *data,size_t n,int timeout){
    int64_t until=ct_now()+timeout;
    while(n){if(!ready(fd,POLLOUT,until))return 0;ssize_t s=send(fd,data,n,0);if(s<0&&(errno==EINTR||errno==EAGAIN||errno==EWOULDBLOCK))continue;if(s<=0)return 0;data+=s;n-=(size_t)s;}return 1;
}
static int more(int fd,char *r,size_t cap,size_t *n,int64_t until){
    if(*n+1>=cap||!ready(fd,POLLIN,until))return 0;
    ssize_t k=recv(fd,r+*n,cap-*n-1,0);if(k<=0)return 0;*n+=(size_t)k;r[*n]=0;return 1;
}
static int chunk(const char *raw,size_t n,char *out){
    size_t at=0,w=0;
    for(;;){
        size_t i=at,k=0,digits=0;
        for(;i<n&&raw[i]!='\r';i++){
            unsigned char c=raw[i];if(!isxdigit(c)||++digits>8)return -1;
            k=k*16+(isdigit(c)?c-'0':tolower(c)-'a'+10);if(k>4096)return -1;
        }
        if(i+1>=n)return 0;
        if(!digits||raw[i+1]!='\n')return -1;
        at=i+2;
        if(k==0){if(n-at<2)return 0;if(raw[at]!='\r'||raw[at+1]!='\n')return -1;out[w]=0;return 1;}
        if(k>4096-w)return -1;
        if(n-at<k+2)return 0;
        if(raw[at+k]!='\r'||raw[at+k+1]!='\n'||memchr(raw+at,0,k))return -1;
        memcpy(out+w,raw+at,k);w+=k;at+=k+2;
    }
}
int ct_read_http(int fd,CtHttp *m,int timeout){
    char raw[16384];size_t n=0;int64_t until=ct_now()+timeout;char *split;raw[0]=0;memset(m,0,sizeof *m);
    while(!(split=strstr(raw,"\r\n\r\n"))){if(n>8192||!more(fd,raw,sizeof raw,&n,until)||memchr(raw,0,n))return 0;}
    size_t head=(size_t)(split-raw)+4;if(head>8192)return 0;
    char *line=strstr(raw,"\r\n");if(!line||(size_t)(line-raw)>=sizeof m->first)return 0;
    memcpy(m->first,raw,(size_t)(line-raw));m->first[line-raw]=0;
    int len=-1,te=0,auth=0;char *p=line+2;
    while(p<split){char *end=strstr(p,"\r\n");if(!end||end>split)return 0;char *colon=memchr(p,':',(size_t)(end-p));if(!colon)return 0;
        char *v=colon+1;while(v<end&&(*v==' '||*v=='\t'))++v;
        size_t kl=(size_t)(colon-p),vl=(size_t)(end-v);while(vl&&(v[vl-1]==' '||v[vl-1]=='\t'))--vl;
        if(kl==14&&!strncasecmp(p,"Content-Length",kl)){
            if(len!=-1||!vl||vl>5)return 0;
            len=0;for(size_t i=0;i<vl;i++){if(!isdigit((unsigned char)v[i]))return 0;len=len*10+v[i]-'0';}if(len>4096)return 0;
        }else if(kl==17&&!strncasecmp(p,"Transfer-Encoding",kl)){if(te||vl!=7||strncasecmp(v,"chunked",7))return 0;te=1;}
        else if(kl==13&&!strncasecmp(p,"Authorization",kl)){if(auth++||vl>=sizeof m->auth)return 0;memcpy(m->auth,v,vl);m->auth[vl]=0;}
        p=end+2;
    }
    if(te&&len!=-1)return 0;
    if(te){int r;while((r=chunk(raw+head,n-head,m->body))==0){if(!more(fd,raw,sizeof raw,&n,until))return 0;}return r==1;}
    if(len<0)len=0;
    while(n-head<(size_t)len){if(!more(fd,raw,sizeof raw,&n,until))return 0;}
    if(memchr(raw+head,0,(size_t)len))return 0;
    memcpy(m->body,raw+head,(size_t)len);m->body[len]=0;return 1;
}
int ct_reply(int fd,int code,const char *body){
    const char *reason=code==200?"OK":code==400?"Bad Request":code==401?"Unauthorized":code==404?"Not Found":code==409?"Conflict":code==501?"Not Implemented":"Error";
    char header[256];int n=snprintf(header,sizeof header,"HTTP/1.1 %d %s\r\nContent-Type: application/json\r\nContent-Length: %zu\r\nConnection: close\r\nCache-Control: no-store\r\n\r\n",code,reason,strlen(body));
    return n>0&&ct_write(fd,header,(size_t)n,600)&&ct_write(fd,body,strlen(body),600);
}
int ct_agent_addr(const char *url,struct sockaddr_in *addr,int loop){
    if(strncmp(url,"http://",7))return 0;
    const char *p=url+7,*colon=strchr(p,':');if(!colon||colon-p>15||colon==p)return 0;
    char ip[16];memcpy(ip,p,(size_t)(colon-p));ip[colon-p]=0;
    const char *s=colon+1;if(!isdigit((unsigned char)*s))return 0;
    int port=0;while(isdigit((unsigned char)*s)){port=port*10+*s++-'0';if(port>65535)return 0;}
    if(port<1024||strcmp(s,"/console/events"))return 0;
    memset(addr,0,sizeof *addr);addr->sin_family=AF_INET;addr->sin_port=htons((uint16_t)port);
    return inet_pton(AF_INET,ip,&addr->sin_addr)==1&&ct_private(addr->sin_addr,loop);
}
int ct_callback(const char *url,const char *token,const char *body,int loop,CtHttp *reply){
    struct sockaddr_in a;if(!ct_agent_addr(url,&a,loop))return 0;
    int fd=socket(AF_INET,SOCK_STREAM,0);if(fd<0)return 0;
    int ok=0;if(!ct_nonblock(fd))goto done;
    if(connect(fd,(struct sockaddr*)&a,sizeof a)<0){
        if(errno!=EINPROGRESS||!ready(fd,POLLOUT,ct_now()+450))goto done;
        int err=0;socklen_t l=sizeof err;if(getsockopt(fd,SOL_SOCKET,SO_ERROR,&err,&l)||err)goto done;
    }
    char head[512],ip[16];if(!inet_ntop(AF_INET,&a.sin_addr,ip,sizeof ip))goto done;
    int n=snprintf(head,sizeof head,"POST /console/events HTTP/1.1\r\nHost: %s:%d\r\nAuthorization: Bearer %s\r\nContent-Type: application/json\r\nContent-Length: %zu\r\nConnection: close\r\n\r\n",ip,ntohs(a.sin_port),token,strlen(body));
    if(n<=0||(size_t)n>=sizeof head||!ct_write(fd,head,(size_t)n,450)||!ct_write(fd,body,strlen(body),450)||!ct_read_http(fd,reply,750))goto done;
    int code=0;if(sscanf(reply->first,"HTTP/1.%*1d %d",&code)==1&&code>=200&&code<300)ok=1;
done:close(fd);return ok;
}

int ct_fetch_overlay(const char *url,const char *token,const char *dest,int loop){
    struct sockaddr_in a;if(!ct_agent_addr(url,&a,loop))return 0;
    int fd=socket(AF_INET,SOCK_STREAM,0);if(fd<0)return 0;
    int status=0;FILE *out=NULL;char tmp[1100];tmp[0]=0;
    if(!ct_nonblock(fd))goto done;
    if(connect(fd,(struct sockaddr*)&a,sizeof a)<0){
        if(errno!=EINPROGRESS||!ready(fd,POLLOUT,ct_now()+600))goto done;
        int err=0;socklen_t l=sizeof err;if(getsockopt(fd,SOL_SOCKET,SO_ERROR,&err,&l)||err)goto done;
    }
    char head[512],ip[16];if(!inet_ntop(AF_INET,&a.sin_addr,ip,sizeof ip))goto done;
    int n=snprintf(head,sizeof head,"GET /console/overlay HTTP/1.1\r\nHost: %s:%d\r\nAuthorization: Bearer %s\r\nConnection: close\r\n\r\n",ip,ntohs(a.sin_port),token);
    if(n<=0||(size_t)n>=sizeof head||!ct_write(fd,head,(size_t)n,600))goto done;
    int64_t until=ct_now()+4000;char raw[8192];size_t got=0;char *split=NULL;raw[0]=0;
    while(!(split=strstr(raw,"\r\n\r\n"))){if(!more(fd,raw,sizeof raw,&got,until))goto done;}
    int code=0;if(sscanf(raw,"HTTP/1.%*1d %d",&code)!=1)goto done;
    if(code==204){remove(dest);status=204;goto done;}
    if(code!=200)goto done;
    long len=-1;
    for(char *p=strstr(raw,"\r\n");p&&p<split;p=strstr(p+2,"\r\n")){
        if(!strncasecmp(p+2,"Content-Length:",15)){len=strtol(p+17,NULL,10);break;}
    }
    if(len<16||len>(8L<<20))goto done;
    if(snprintf(tmp,sizeof tmp,"%s.tmp",dest)>=(int)sizeof tmp){tmp[0]=0;goto done;}
    out=fopen(tmp,"wb");if(!out)goto done;
    size_t head_len=(size_t)(split-raw)+4,have=got-head_len;long left=len;
    if(have){if(fwrite(raw+head_len,1,have,out)!=have)goto done;
        left-=(long)have;}
    while(left>0){
        if(!ready(fd,POLLIN,until))goto done;
        ssize_t k=recv(fd,raw,sizeof raw<(size_t)left?sizeof raw:(size_t)left,0);if(k<=0)goto done;
        if(fwrite(raw,1,(size_t)k,out)!=(size_t)k)goto done;
        left-=k;
    }
    if(fclose(out)){out=NULL;goto done;}
    out=NULL;
#if defined(CYBERTIME_PS4) || defined(CYBERTIME_PS5)
    chmod(tmp,0666);
#endif
    if(!rename(tmp,dest)){tmp[0]=0;status=200;}
done:
    if(out)fclose(out);
    if(tmp[0])remove(tmp);
    close(fd);return status;
}
