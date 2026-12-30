#include "../src/controller_status.h"
#include <assert.h>
static void sample(const char *p,const char *s){
    FILE *f=fopen(p,"w");assert(f);fputs(s,f);fclose(f);
}
int main(int argc,char **argv){
    assert(argc==2);const char *p=argv[1];
    assert(!ct_multi_ready(p,3,11000));
    sample(p,"6 10000 3 1\n");
    assert(ct_multi_ready(p,3,11000));
    assert(!ct_multi_ready(p,4,11000));
    assert(!ct_multi_ready(p,3,9999));
    assert(!ct_multi_ready(p,3,14000));
    sample(p,"7 10000 4 0\n");assert(!ct_multi_ready(p,4,11000));
    sample(p,"8 10000 4 1 x\n");assert(!ct_multi_ready(p,4,11000));
    sample(p,"9 10000\n");assert(!ct_multi_ready(p,3,11000));
    remove(p); puts("PASS: 8 readiness checks");
}
