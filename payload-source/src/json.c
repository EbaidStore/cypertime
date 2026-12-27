#include "json.h"
#include <ctype.h>
#include <limits.h>
#include <stdlib.h>
#include <string.h>
#include <stdio.h>
static void ws(const char **p){while(**p&&strchr(" \t\r\n",**p))++*p;}
static int hex4(const char **p,unsigned *n){
    *n=0;for(int i=0;i<4;i++){unsigned char c=(unsigned char)**p;if(!isxdigit(c))return 0;++*p;*n=*n*16+(isdigit(c)?c-'0':tolower(c)-'a'+10);}return 1;
}
static int put(char *dst,size_t cap,size_t *n,unsigned c){
    if(!c||*n+1>=cap)return 0;
    dst[(*n)++]=(char)c;return 1;
}
static int utf8(char *d,size_t c,size_t *n,unsigned v){
    if(v<128)return put(d,c,n,v);
    if(v<2048)return put(d,c,n,0xc0|(v>>6))&&put(d,c,n,0x80|(v&63));
    if(v<65536)return put(d,c,n,0xe0|(v>>12))&&put(d,c,n,0x80|((v>>6)&63))&&put(d,c,n,0x80|(v&63));
    return v<=0x10ffff&&put(d,c,n,0xf0|(v>>18))&&put(d,c,n,0x80|((v>>12)&63))&&put(d,c,n,0x80|((v>>6)&63))&&put(d,c,n,0x80|(v&63));
}
static int str(const char **p,char *d,size_t cap){
    size_t n=0;if(**p!='"')return 0;++*p;
    while(**p&&**p!='"'){
        unsigned char v=(unsigned char)*(*p)++;if(v<32)return 0;
        if(v=='\\'){
            v=(unsigned char)**p;if(!v)return 0;++*p;
            if(v=='u'){
                unsigned u,w;if(!hex4(p,&u))return 0;
                if(u>=0xd800&&u<=0xdbff){if(**p!='\\'||(*p)[1]!='u')return 0;*p+=2;if(!hex4(p,&w)||w<0xdc00||w>0xdfff)return 0;u=0x10000+((u-0xd800)<<10)+w-0xdc00;}
                else if(u>=0xdc00&&u<=0xdfff)return 0;
                if(!utf8(d,cap,&n,u))return 0;
                continue;
            }
            const char *esc="bfnrt",*e=strchr(esc,v);
            if(e)v=(unsigned char)"\b\f\n\r\t"[e-esc];
            else if(v!='"'&&v!='\\'&&v!='/')return 0;
        }
        if(!put(d,cap,&n,v))return 0;
    }
    if(**p!='"')return 0;
    ++*p;d[n]=0;return 1;
}
int json_parse(const char *p,CtJson *j){
    j->count=0;ws(&p);if(*p!='{')return 0;++p;ws(&p);
    if(*p=='}'){++p;ws(&p);return !*p;}
    for(;;){
        if(j->count>=CT_MAX_FIELDS)return 0;
        CtField *f=&j->fields[j->count];ws(&p);
        if(!str(&p,f->key,sizeof f->key))return 0;
        for(int i=0;i<j->count;i++)if(!strcmp(f->key,j->fields[i].key))return 0;
        ws(&p);if(*p!=':')return 0;++p;ws(&p);
        if(*p=='"'){f->type='s';if(!str(&p,f->value,sizeof f->value))return 0;}
        else{
            const char *start=p;f->type='n';
            if(!strncmp(p,"true",4)){p+=4;f->type='b';}
            else if(!strncmp(p,"false",5)){p+=5;f->type='b';}
            else if(!strncmp(p,"null",4)){p+=4;f->type='0';}
            else{
                if(*p=='-')++p;
                if(!isdigit((unsigned char)*p))return 0;
                if(*p=='0')++p;else while(isdigit((unsigned char)*p))++p;
            }
            size_t n=(size_t)(p-start);if(n>=sizeof f->value)return 0;memcpy(f->value,start,n);f->value[n]=0;
        }
        ++j->count;ws(&p);if(*p=='}'){++p;ws(&p);return !*p;}if(*p!=',')return 0;++p;
    }
}
const char *json_get(const CtJson *j,const char *k,char t){for(int i=0;i<j->count;i++)if(j->fields[i].type==t&&!strcmp(j->fields[i].key,k))return j->fields[i].value;return NULL;}
int json_int(const CtJson *j,const char *k,int fb){const char *v=json_get(j,k,'n');if(!v)return fb;char *end;long long n=strtoll(v,&end,10);return *end||n<INT_MIN||n>INT_MAX?fb:(int)n;}
int json_bool(const CtJson *j,const char *k,int fb){const char *v=json_get(j,k,'b');return v?!strcmp(v,"true"):fb;}
int json_quote(char *d,size_t cap,const char *s){
    size_t n=0;if(cap<3)return 0;d[n++]='"';
    for(;*s;s++){unsigned char c=(unsigned char)*s;
        if(c=='"'||c=='\\'){if(n+2>=cap)return 0;d[n++]='\\';d[n++]=(char)c;}
        else if(c<32){if(n+6>=cap)return 0;snprintf(d+n,7,"\\u%04x",c);n+=6;}
        else{if(n+1>=cap)return 0;d[n++]=(char)c;}
    }
    if(n+2>cap)return 0;
    d[n++]='"';d[n]=0;return 1;
}
