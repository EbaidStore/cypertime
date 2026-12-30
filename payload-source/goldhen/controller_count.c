// Read connection metadata only. Never open a pad or consume a button sample.
// Standalone translation unit: the 0.5.2 SDK pad header has an untyped
// placeholder for controller information. Use the typed OpenOrbis ABI here.
#include <stdint.h>
#include <stddef.h>
#include <orbis/UserService.h>
#include <orbis/_types/pad.h>

typedef struct {
    float density;
    uint16_t resolution_x, resolution_y;
    uint8_t deadzone_l, deadzone_r, connection_type, count;
    int32_t connected, device_class;
    uint8_t reserved[8];
} CtControllerInfo;
_Static_assert(offsetof(CtControllerInfo,connected)==12, "pad info layout");
extern int32_t scePadGetHandle(int32_t, uint32_t, uint32_t);
extern int32_t scePadGetControllerInformation(int32_t, CtControllerInfo *);

int ct_connected_pads(void) {
    OrbisUserServiceLoginUserIdList users;
    for (int i=0;i<ORBIS_USER_SERVICE_MAX_LOGIN_USERS;i++) users.userId[i]=-1;
    if(sceUserServiceGetLoginUserIdList(&users)!=0) return -1;
    int32_t seen[ORBIS_USER_SERVICE_MAX_LOGIN_USERS];
    int used=0, connected=0, incomplete=0;
    for(int i=0;i<ORBIS_USER_SERVICE_MAX_LOGIN_USERS;i++){
        int32_t uid=users.userId[i];
        if(uid<0 || uid==ORBIS_USER_SERVICE_USER_ID_SYSTEM) continue;
        int32_t h=scePadGetHandle(uid,ORBIS_PAD_PORT_TYPE_STANDARD,0);
        if(h<0){incomplete=1;continue;}
        int j=0;
        while(j<used && seen[j]!=h) j++;
        if(j!=used) continue;
        seen[used++]=h;
        CtControllerInfo info={0};
        if(scePadGetControllerInformation(h,&info)!=0 ||
            (info.connected!=0 && info.connected!=1)){incomplete=1;continue;}
        connected+=info.connected;
    }
    // Never guess when a user is logged in without a readable game pad.
    return incomplete || used==0 ? -1 : connected;
}
