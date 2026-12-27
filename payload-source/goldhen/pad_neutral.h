#ifndef CT_PAD_NEUTRAL_H
#define CT_PAD_NEUTRAL_H
/* Field names follow OpenOrbis OrbisPadData (orbis/_types/pad.h): quat, vel, acell.
   Never fixed offsets. Connection metadata, timestamp, count and unknown/ext bytes are untouched. */
#define CT_PAD_NEUTRAL(p) do { \
    (p)->buttons=0; \
    (p)->leftStick.x=(p)->leftStick.y=128; \
    (p)->rightStick.x=(p)->rightStick.y=128; \
    (p)->analogButtons.l2=(p)->analogButtons.r2=0; \
    (p)->quat.x=(p)->quat.y=(p)->quat.z=0.0f; (p)->quat.w=1.0f; \
    (p)->vel.x=(p)->vel.y=(p)->vel.z=0.0f; \
    (p)->acell.x=(p)->acell.y=(p)->acell.z=0.0f; \
    (p)->touch.fingers=0; \
} while(0)
#endif
