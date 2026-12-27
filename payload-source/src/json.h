#ifndef CT_JSON_H
#define CT_JSON_H
#include <stddef.h>
#define CT_MAX_FIELDS 24
typedef struct { char key[48], value[512]; char type; } CtField;
typedef struct { CtField fields[CT_MAX_FIELDS]; int count; } CtJson;
int json_parse(const char *s,CtJson *j);
const char *json_get(const CtJson *j,const char *key,char type);
int json_int(const CtJson *j,const char *key,int fallback);
int json_bool(const CtJson *j,const char *key,int fallback);
int json_quote(char *dst,size_t cap,const char *src);
#endif
