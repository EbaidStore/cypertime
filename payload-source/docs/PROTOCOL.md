# CyberTime independent userland protocol 0.2 (backward-compatible v1 HTTP)

Compatibility target: CyberTime 1.3 Link RC, service playtime-guard, proto=1, port 34288. IPv4 only. The Linux test binary starts bound to loopback; --lan explicitly opts in to LAN listener and discovery. PS4 target listens on LAN and rejects non-private peer IPv4 addresses. No TLS; lab only.

All endpoints other than GET /api/health require Authorization: Bearer [device token].
- GET /api/health → service, proto, version, platform.
- GET /api/status → deviceName, state (idle/running/paused), remainingSeconds, lockInput=false, capabilities, notificationResult (null until attempted, bool indicates adapter result, not proof of visible overlay).
- POST /api/device {"name":"PS4-01"} → saved while idle.
- POST /api/agent {"url":"http://192.168.1.10:5082/console/events","intervalMs":5000,"enabled":true} → saves agent. Only numeric private IPv4, port 1024–65535, exact path; no DNS or redirects; loopback allowed in Linux test.
- POST /api/agent {"url":"","enabled":false} → disables heartbeats while idle and no pending event.
- POST /api/session/start {"minutes":60,"mode":"session","scope":"session","leaseSeconds":300,"clearBill":true} → starts if idle, paired agent enabled and no pending event. 1–1440 minutes, 1–86400 lease seconds.
- POST /api/session/extend {"minutes":30} → increase remaining time (cap 1440 minutes).
- POST /api/session/pause {}
- POST /api/session/resume {}
- POST /api/session/stop {"powerAction":"none"} → stop; idempotent when idle.
- POST /api/lease {"seconds":300} → renew while active.
- POST /api/notification/test {} → attempt platform notification; simulated on Linux.
- POST /api/lock → 501 (not supported); power actions other than none, mode in_game and scope daily → 501.
- Invalid input / malformed HTTP → 400/409, bad token → 401, unknown route → 404, unsupported → 501.
- Successful mutation returns {"ok":true}.
- LAN announcement periodically sends JSON to broadcast UDP 34290. Includes service, name, port, version, platform; no secret.
- Agent POST sends {"status":{...},"events":[]} with same bearer; an expiry/lost-lease event is sent until an explicit HTTP 2xx flat JSON {"ok":true,...} acknowledgement, excluding dormant. Response leaseSeconds and intervalMs update runtime timers when valid.
- Request max body 4096 bytes, headers 8192; accepts fixed Content-Length or bounded simple chunked framing; flat scalar JSON only, no nested requests, duplicate field names rejected. Not production-grade; no TLS or replay defense.
- Core clock does not depend on network time. Active session and pending event not persisted. Restart requires server reconciliation.


## Cooperative freeze-gate lab
Status adds capabilities.cooperativeGameGate=true, capabilities.gameFreeze=false, and
gameGate: {requested:"playing"|"frozen",published:boolean,probe:{acknowledged:boolean,applied:"playing"|"frozen"|"unknown",ticks:number|null}}.
A successful timer mutation still returns ok=true; gameGatePublished is only local message publication, never physical freeze confirmation. Existing 1.3 does not interpret these added fields. lockInput=false always.
- Local state file: <config>.gate, atomic replace with CTG1 boot revision allow until_ms. Random nonsecret boot nonce is distinct from token, revision increases on mode transition, permission never lasts over five seconds or past lease/session deadline.
- Local ACK file: <config>.gate-ack, CTA1 boot revision applied_allow observed_ms ticks. Boot and revision must match, age <=2500ms. ACK is supplied by cooperative code after it actually applies the permission to its own update loop. No unverified PS4 freeze claim. Missing/stale grant means no simulation steps.
- The probe is an independent cooperative test process. Game integration must service render/UI/audio separately and keep state unchanged while frozen. No universal hooks, OS process suspension, kernel offsets, controller lock or PRX included. Storage and local process trust must be revisited for production.

## v0.3 input filter (instead of game freezing)
- Local explicit laboratory arm file <config>.input-arm must contain CYBERTIME_INPUT_LAB_ENABLE_V1. No arm = passthrough. After arming, no fresh grant = neutral input; remove marker for emergency passthrough.
- <config>.input-ack is separate from the cooperative freeze probe; successful sample count is acknowledged only after filtering/pass-through. Status inputGate: {requested:"locked"|"unlocked",armed:boolean,acknowledged:boolean,applied:"locked"|"unlocked"|"unarmed"|"unknown",source:"ps4-hook"|"linux-test"|"none",samples:number}. Fresh matching acknowledgement, actual platform and sample count are needed for a PS4 report. Local file and hardware trust are experimental.
- Linux-test reports never set lockInput or capabilities.inputLock true. PS4 hardwareVerified remains false. Persistent overlay, disconnectController, powerControl remain false.
- For PS4 adapter build, goldhen/cybertime_input.c uses external GoldHEN SDK plus OpenOrbis Pad.h. Neither hardware ABI nor simultaneous hooks tested. No kernel patches.
