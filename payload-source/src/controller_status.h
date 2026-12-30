#ifndef CT_CONTROLLER_STATUS_H
#define CT_CONTROLLER_STATUS_H
#include <stdint.h>
#include <stdio.h>
/* Read a single bounded, atomic status snapshot; never trust old or mismatched samples. */
static inline int ct_multi_ready(const char *path,int count,int64_t now){
    if(count<3 || count>4 || now<0)return 0;
    FILE *f=fopen(path,"r");
    if(!f)return 0;
    char line[96]; size_t n=fread(line,1,sizeof line-1,f);
    int ok=!ferror(f) && n>0 && n<sizeof line-1;
    fclose(f);
    if(!ok)return 0;
    line[n]=0;
    unsigned seq; long long at; int pads,ready; char extra;
    return sscanf(line,"%9u %18lld %2d %1d %c",&seq,&at,&pads,&ready,&extra)==4 &&
           seq>0 && at>=0 && at<=now && now-at<=3000 && pads==count && ready==1;
}
#endif
