/* Cooperative game-side interface. Integrate into the owned game's safe update
 * boundary; never install in arbitrary games or hook system processes. */
#ifndef CT_GAME_FREEZE_H
#define CT_GAME_FREEZE_H
#include "../src/gate.h"
typedef struct {
    char state_path[CT_GATE_PATH],ack_path[CT_GATE_PATH];
    CtGate snapshot;
    uint64_t ticks;
    int allowed,valid;
    int64_t last_ack_ms;
    uint64_t last_ack_revision;
    int last_ack_allow;
    char last_ack_boot[CT_GATE_BOOT];
} CtGameFreeze;
int ct_game_init(CtGameFreeze *g,const char *config_path);
/* Invoke on the game update thread at a safe frame boundary.
 * true = run one simulation step; false = keep the last game state.
 * The caller must still service UI/render/audio/network as appropriate. */
int ct_game_can_step(CtGameFreeze *g,int64_t now);
void ct_game_step_completed(CtGameFreeze *g);
/* Call after applying the gate to the actual game loop. */
int ct_game_feedback(CtGameFreeze *g,int64_t now);
#endif
