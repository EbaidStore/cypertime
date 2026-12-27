#!/usr/bin/env bash
# Isolated developer smoke test, never a production launcher.
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d)
app_pid=
cleanup() {
  if [[ -n "$app_pid" ]]; then kill "$app_pid" 2>/dev/null || true; wait "$app_pid" || true; fi
  if [[ ${KEEP_CYBERCAFE_LAB_LOGS:-} == 1 ]]; then printf 'Lab logs: %s\n' "$work"; else rm -rf -- "$work"; fi
}
trap cleanup EXIT
umask 077
unset ASPNETCORE_URLS ASPNETCORE_ENVIRONMENT ConnectionStrings__CyberCafe CYBERCAFE_DEMO
openssl req -x509 -newkey rsa:2048 -nodes -days 1 -subj '/CN=127.0.0.1' \
  -addext 'subjectAltName=IP:127.0.0.1' -keyout "$work/key.pem" -out "$work/cert.pem" > "$work/cert.log" 2>&1
export CYBERCAFE_PORT=55083 CYBERCAFE_SIMULATOR_CHANNEL=1 CYBERCAFE_DB="$work/lab.db"
export CYBERCAFE_PLATFORM_PASSWORD="$(openssl rand -hex 20)"
export Kestrel__Certificates__Default__Path="$work/cert.pem" Kestrel__Certificates__Default__KeyPath="$work/key.pem"
cd "$root/server/CyberCafe.Api"
dotnet build --disable-build-servers -v q
dotnet bin/Debug/net8.0/CyberCafe.Api.dll > "$work/server.log" 2>&1 &
app_pid=$!
ready=0
for _ in $(seq 1 40); do
  if ! kill -0 "$app_pid" 2>/dev/null; then break; fi
  if curl -fsS --cacert "$work/cert.pem" https://127.0.0.1:55083/api/health -o "$work/health" 2> "$work/curl.log"; then ready=1; break; fi
  sleep .25
done
if [[ $ready != 1 ]]; then tail -25 "$work/server.log"; exit 1; fi
python3 "$root/simulator/test_cloud_channel.py" https://127.0.0.1:55083 "$work/cert.pem"
