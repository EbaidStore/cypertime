#ifndef CT_FREEZE_H
#define CT_FREEZE_H
/* Running game processes (PS4: CUSA..., PS5: PPSA... and CUSA...). System apps (NPXS...) are never listed. */
#define CT_GAMES_MAX 8
typedef struct { int pid; int stopped; char title[16]; } CtGame;
/* Returns how many games were found (<= max), or -1 when the process list could not be read. */
int ct_games_list(CtGame *out,int max);
/* SIGSTOP (stop=1) or SIGCONT (stop=0) one game process. Returns 1 on success. */
int ct_game_signal(int pid,int stop);
/* freeze=1 stops every running game process, freeze=0 resumes them.
   Returns 1 when every signal succeeded; *games receives how many game processes were found. */
int ct_freeze_apply(int freeze,int *games);
#endif
