#!/usr/bin/env bash
# Starts the payload simulator, then runs the end-to-end test against a shop server.
#   ./run_e2e.sh http://127.0.0.1:5080
set -e
BASE="${1:-http://127.0.0.1:5080}"
TOKEN="${SIM_TOKEN:-a91f2c7d4e6b8a0c1d3e5f7092a4b6c8}"
python3 "$(dirname "$0")/payload_sim.py" --name PS4-SIM --port 34288 --token "$TOKEN" &
SIM=$!
trap 'kill $SIM 2>/dev/null || true' EXIT
sleep 1
python3 "$(dirname "$0")/e2e_test.py" --base "$BASE" --console http://127.0.0.1:34288 --token "$TOKEN"
