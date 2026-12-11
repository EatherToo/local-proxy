#!/usr/bin/env bash
# Control-plane lifecycle e2e against a temp data dir (no UI).
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
export PATH="/opt/homebrew/bin:$PATH"

BIN="${FLASHPROXYD_BIN:-$ROOT/dist/FlashProxy.app/Contents/MacOS/flashproxyd}"
if [[ ! -x "$BIN" ]]; then
  echo "building flashproxyd..."
  (cd "$ROOT" && go build -o /tmp/flashproxyd ./cmd/flashproxyd)
  BIN=/tmp/flashproxyd
fi

DATA="$(mktemp -d /tmp/flashproxy-e2e.XXXXXX)"
cleanup() {
  if [[ -n "${KPID:-}" ]]; then kill "$KPID" 2>/dev/null || true; wait "$KPID" 2>/dev/null || true; fi
  rm -rf "$DATA"
}
trap cleanup EXIT

"$BIN" --data-dir "$DATA" >"$DATA/kernel.log" 2>&1 &
KPID=$!
for _ in $(seq 1 50); do
  [[ -f "$DATA/run/discovery.json" ]] && break
  sleep 0.1
done
[[ -f "$DATA/run/discovery.json" ]] || { echo "discovery missing"; cat "$DATA/kernel.log"; exit 1; }

PORT=$(python3 -c "import json;print(json.load(open('$DATA/run/discovery.json'))['port'])")
TOKEN=$(python3 -c "import json;print(json.load(open('$DATA/run/discovery.json'))['token'])")
HOST="127.0.0.1:$PORT"
auth=(-H "Authorization: Bearer $TOKEN" -H "Host: $HOST" -H "Content-Type: application/json")

OUT="$DATA/out"
mkdir -p "$OUT"
# Never write into $DATA/config.json — that is the kernel's live config path.
curl -fsS "${auth[@]}" "http://$HOST/v1/health" -o "$OUT/health.json"
curl -fsS "${auth[@]}" "http://$HOST/v1/state" -o "$OUT/state.json"
curl -fsS "${auth[@]}" "http://$HOST/v1/config" -o "$OUT/config.json"
curl -fsS "${auth[@]}" "http://$HOST/v1/requests?limit=10" -o "$OUT/requests.json"
curl -fsS "${auth[@]}" "http://$HOST/v1/logs?limit=10" -o "$OUT/logs.json"

python3 - <<PY
import json
from pathlib import Path
out = Path("$OUT")
state = json.loads((out/"state.json").read_text())["data"]
# Mode B may already be running from first-run enabled=true autostart.
assert state["modes"]["a"]["phase"] in ("stopped", "running")
assert state["modes"]["b"]["phase"] in ("stopped", "running")
cfg = json.loads((out/"config.json").read_text())["data"]
assert "config" in cfg and "revision" in cfg
assert cfg["config"]["mode_b"]["local_port"] == 10087
reqs = json.loads((out/"requests.json").read_text())["data"]
assert "cursor" in reqs
logs = json.loads((out/"logs.json").read_text())["data"]
assert "cursor" in logs
print("shapes ok; default port", cfg["config"]["mode_b"]["local_port"], "rev", cfg["revision"],
      "b_phase", state["modes"]["b"]["phase"])
PY

python3 - <<PY
import json, socket
from pathlib import Path
out = Path("$OUT")
cfg = json.loads((out/"config.json").read_text())["data"]
c = cfg["config"]
s = socket.socket(); s.bind(("127.0.0.1", 0)); bport = s.getsockname()[1]; s.close()
c["mode_a"]["system_proxy_enabled"] = False
c["mode_b"]["local_port"] = bport
c["mode_b"]["rules_text"] = f"https://example.com  127.0.0.1:{bport}/ex\n"
body = json.dumps({"base_revision": cfg["revision"], "candidate": c}).encode()
(out/"apply.json").write_bytes(body)
(out/"bport.txt").write_text(str(bport))
PY

curl -fsS "${auth[@]}" -H "Idempotency-Key: e2e-apply" -X PUT --data-binary @"$OUT/apply.json" \
  "http://$HOST/v1/config" -o "$OUT/applied.json"
REV=$(python3 -c "import json;print(json.load(open('$OUT/applied.json'))['data']['revision'])")
BPORT=$(cat "$OUT/bport.txt")
echo "applied revision=$REV port=$BPORT"

post_mode() {
  local key="$1" path="$2" body="$3" out="$4"
  curl -fsS "${auth[@]}" -H "Idempotency-Key: $key" -X POST --data "$body" "$path" -o "$out"
}

echo "== mode A start/stop =="
post_mode e2e-a1 "http://$HOST/v1/modes/a/start" "{\"base_revision\":$REV}" "$OUT/a1.json"
python3 -c "import json;a=json.load(open('$OUT/a1.json'))['data']['modes']['a'];assert a['phase']=='running' and a['enabled'] is True;print('A start',a.get('listen_address'))"
post_mode e2e-a2 "http://$HOST/v1/modes/a/stop" "{\"base_revision\":$REV}" "$OUT/a2.json"
python3 -c "import json;a=json.load(open('$OUT/a2.json'))['data']['modes']['a'];assert a['phase']=='stopped' and a['enabled'] is False;print('A stop ok')"

echo "== mode B start/stop x2 =="
for i in 1 2; do
  post_mode "e2e-b-start-$i" "http://$HOST/v1/modes/b/start" "{\"base_revision\":$REV}" "$OUT/b${i}s.json"
  python3 -c "import json;b=json.load(open('$OUT/b${i}s.json'))['data']['modes']['b'];assert b['phase']=='running';print('B$i start',b.get('listen_address'))"
  post_mode "e2e-b-stop-$i" "http://$HOST/v1/modes/b/stop" "{\"base_revision\":999999}" "$OUT/b${i}t.json"
  python3 -c "import json;b=json.load(open('$OUT/b${i}t.json'))['data']['modes']['b'];assert b['phase']=='stopped' and b['enabled'] is False;print('B$i stop ok')"
done

echo "E2E PASS"
