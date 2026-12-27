/* Overlay drawing checks on Linux: CTO1 decoding, tiled addressing is a perfect permutation for
   1080p/4K on PS4 and PS4 Pro layouts, and drawing into a tiled buffer equals drawing linear. */
#include "../goldhen/tv_overlay.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#define CHECK(c) do{if(!(c)){fprintf(stderr,"FAIL %s:%d %s\n",__FILE__,__LINE__,#c);return 1;}}while(0)
static int permutation(uint32_t w,uint32_t h,int neo){
    uint32_t macro_h=neo?128:64,ph=(h+macro_h-1)/macro_h*macro_h;size_t n=(size_t)w*ph;
    unsigned char *hit=calloc(n,1);if(!hit)return 0;
    for(uint32_t y=0;y<ph;y++)for(uint32_t x=0;x<w;x++){
        uint64_t o=ct_tiled_offset(x,y,w,neo);
        if(o%4||o/4>=n||hit[o/4]){free(hit);return 0;}hit[o/4]=1;}
    free(hit);return 1;
}
int main(int argc,char **argv){
    CHECK(permutation(1920,1080,0));CHECK(permutation(1920,1080,1));
    CHECK(permutation(3840,2160,1));CHECK(permutation(1280,720,0));
    printf("PASS tiling: 720p/1080p/4K addresses are a permutation (PS4 and PS4 Pro)\n");
    uint8_t *file=NULL;size_t n=0;
    if(argc>1){FILE *f=fopen(argv[1],"rb");CHECK(f);fseek(f,0,SEEK_END);n=(size_t)ftell(f);rewind(f);file=malloc(n);CHECK(fread(file,1,n,f)==n);fclose(f);}
    else{ /* 4x2 image: 3 opaque red, 5 transparent */
        static uint8_t t[]={'C','T','O','1',4,0,2,0,128,7,0,0, 3,0,0,0,255,255, 5,0,0,0,0,0};file=t;n=sizeof t;}
    CtImage img;CHECK(ct_image_decode(file,n,&img));
    printf("PASS decode CTO1 %ux%u\n",img.w,img.h);
    uint32_t W=1920,H=1080,P=1920,PH=1152;
    uint32_t *lin=calloc((size_t)P*PH,4),*til=calloc((size_t)P*PH,4);CHECK(lin&&til);
    CtSurface a={(uint8_t*)lin,W,H,P,CT_FMT_A8R8G8B8_SRGB,0,0},b=a;b.base=(uint8_t*)til;
    for(int neo=0;neo<2;neo++){
        memset(lin,0,(size_t)P*PH*4);memset(til,0,(size_t)P*PH*4);b.tiled=1;b.neo=neo;
        ct_blit(&a,&img);ct_blit(&b,&img);
        size_t drawn=0;
        for(uint32_t y=0;y<H;y++)for(uint32_t x=0;x<W;x++){
            uint32_t l=lin[(size_t)y*P+x],t=til[ct_tiled_offset(x,y,P,neo)/4];
            CHECK(l==t);drawn+=l!=0;}
        CHECK(drawn>0);
        printf("PASS tiled draw == linear draw (%s), %zu pixels\n",neo?"Pro":"base",drawn);
    }
    if(argc>2){ /* dump linear result as PPM for eyeballing */
        FILE *o=fopen(argv[2],"wb");fprintf(o,"P6 %u %u 255\n",W,H);
        for(size_t i=0;i<(size_t)W*H;i++){uint32_t v=lin[(i/W)*P+i%W];unsigned char c[3]={v>>16,v>>8,v};if(!v){c[0]=40;c[1]=90;c[2]=40;}fwrite(c,1,3,o);}fclose(o);}
    return 0;
}
