#include <assert.h>
#include <stdio.h>
#include "../goldhen/rc5_policy.h"
int main(void){
    assert(!ct_rc5_event_draw(0,0,1000));
    assert(!ct_rc5_event_draw(1,990,1000));
    assert(ct_rc5_event_draw(1,0,1000));
    assert(ct_rc5_event_draw(1,800,1000));
    assert(!ct_rc5_lease_locked(0,1015,1000));
    assert(ct_rc5_lease_locked(0,1015,1015));
    assert(ct_rc5_lease_locked(0,1040,1000));
    assert(ct_rc5_lease_locked(1,1015,1000));
    puts("PASS: one drawing path per recent CPU flip; expired/invalid unlock lease locks");
}
