#!/usr/bin/env bash
# Soak test: bots fly outward in a star while the server logs its memory.
# Shows that exploring further and further doesn't make the server's memory
# grow (only disk use grows, slowly).
#
#   tools/soak.sh [bots] [minutes] [speed m/s]      e.g. tools/soak.sh 16 10 150
#
# Bots load land the way the game does (every chunk within view), which is
# what charts it. The server lets each player load 60 chunks a second, so
# keep the speed at or below about 170 m/s.
#
# Uses a throwaway world in a temporary folder, with a high speed limit so
# the bots cover real distance, and a deliberately small 4 MB cache for
# charted land so it's dropped and reloaded constantly.
set -euo pipefail
BOTS=${1:-8}
MINUTES=${2:-10}
SPEED=${3:-150}
ROOT=$(cd "$(dirname "$0")/.." && pwd)
WORK=$(mktemp -d)
trap 'kill $(jobs -p) 2>/dev/null || true; echo "(files left in $WORK)"' EXIT

echo "building..."
(cd "$ROOT/server" && go build -o "$WORK/driftwide-server" . && go build -o "$WORK/dwbot" ./cmd/dwbot)

cat > "$WORK/server.json" <<EOF
{
  "server": {"name": "Soak test", "listen": "127.0.0.1:7799", "lan_discovery": false, "max_players": 64},
  "advanced": {"data_dir": "$WORK/data", "pow_base_bits": 8, "pow_max_bits": 8, "max_conns_per_ip": 100,
               "max_speed": $((SPEED * 2)), "charted_cache_mb": 4, "stats_log_sec": 15}
}
EOF

cd "$WORK"
./driftwide-server -config server.json > server.log 2>&1 &
sleep 2
echo "flying $BOTS bots outward at $SPEED m/s for $MINUTES minutes..."
for i in $(seq 0 $((BOTS - 1))); do
  ./dwbot -addr 127.0.0.1:7799 -name "Scout$i" -key "bot$i.pem" -pin pin.pem -quiet \
    -explore $((360 * i / BOTS)) -speed "$SPEED" -minutes "$MINUTES" > "bot$i.log" 2>&1 &
  sleep 0.3
done
wait $(jobs -p | tail -n "$BOTS") || true
sleep 1
kill %1 2>/dev/null || true
sleep 1

echo
echo "server stats over the run:"
grep "stats:" server.log | sed 's/^.*stats: /  /'
echo
grep "explore done" bot*.log | sed 's/^/  /'
first=$(grep "stats:" server.log | sed -n '2p' | sed -E 's/.*heap ([0-9.]+) MB.*/\1/')
last=$(grep "stats:" server.log | tail -1 | sed -E 's/.*heap ([0-9.]+) MB.*/\1/')
charted=$(grep "stats:" server.log | tail -1 | sed -E 's/.*\| ([0-9]+) chunks charted.*/\1/')
echo
echo "heap early in the run: ${first} MB, at the end: ${last} MB"
echo "charted chunks: ${charted} (the old format would have needed about $((charted * 45 / 1000000)) MB of memory for them)"
