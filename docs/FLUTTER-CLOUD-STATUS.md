# Native shop client and cloud simulator

The previous phone-as-server document describes an older design, not the native client. The Flutter Android/iOS sources are in `mobile/`. The app reads the shop's shared ASP.NET data at a configured HTTPS origin; a phone is not a server. No hosted test origin currently exists. An Android ARM64 read-only preview has been compiled and its APK signature checked, but it has not been installed on hardware. iPhone build and LAN testing remain open.

## What is working in local tests

- PostgreSQL with `ConnectionStrings__CyberCafe`. Fresh schema only; no conversion of a shop's existing SQLite file. With `CYBERCAFE_DB`, SQLite continues to work for local tests.
- Flutter API and widget tests cover origin safety, signed-in HTTP requests without following redirects, Arabic RTL and theme selection, and stale read-only data.
- An HTTPS-only simulator channel on loopback, enabled with `CYBERCAFE_SIMULATOR_CHANNEL=1` on a fresh throwaway database. An owner's simulator enrollment returns a device-specific credential once, stored hashed on the server. Shop APIs accept a shop user token and simulator polls and acknowledgments accept only that simulator's token.
- Commands have request IDs, expiration and explicit outcomes. Concurrent polls cannot deliver one command twice. An expired unclaimed request can be replaced; a claimed command without acknowledgment is unknown and cannot be automatically reissued. The prototype deliberately blocks further commands after an unknown outcome until safe reconciliation is built.

## Not a production rollout

The lab simulator command records do not change shop sessions, charges or invoices. The Flutter preview does not invoke these commands. A supported real console integration, durable reconciliation of unknown commands, production authentication/rate limits and concurrency tests, release signing, and an HTTPS deployment still need to be validated. No real console, customer account, cloud instance or software release was changed by the tests. Keep the lab endpoints on loopback. Do not point tests at a live shop.

The native APK requires a reachable HTTPS test server and an owner/staff test login to view actual data. It will not enroll or control consoles; the discovery sheet only listens for local announcements. If connection drops, the board labels its last snapshot and does not send or queue changes.
