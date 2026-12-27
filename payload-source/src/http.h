#ifndef CT_HTTP_H
#define CT_HTTP_H
#include <stdint.h>
#include <stddef.h>
#include <netinet/in.h>
typedef struct {char first[256],auth[128],body[4097];} CtHttp;
int64_t ct_now(void);
int ct_private(struct in_addr ip,int allow_loopback);
int ct_nonblock(int fd);
int ct_read_http(int fd,CtHttp *m,int timeout);
int ct_write(int fd,const char *data,size_t n,int timeout);
int ct_reply(int fd,int code,const char *body);
int ct_agent_addr(const char *url,struct sockaddr_in *addr,int loopback);
int ct_callback(const char *url,const char *token,const char *body,int loopback,CtHttp *reply);
/* GET <agent host>/console/overlay into dest (atomic). 204 removes dest. Returns HTTP status, 0 on failure. */
int ct_fetch_overlay(const char *agent_url,const char *token,const char *dest,int loopback);
#endif
