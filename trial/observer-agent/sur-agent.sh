#!/usr/bin/env bash
# sur-agent: tells SurObserver, once a minute, how this server is doing. It only REPORTS (disk use, memory, CPU, the state of the
# Docker containers) in one small JSON body; every threshold is in the observer's configuration (check type "agent"), so editing
# this script on a compromised host cannot silence an alarm, and a threshold change needs no change here.
#
#   * outbound only: one HTTPS POST to https://observer.surnet.ir/ingest/v1/beat; it listens on nothing;
#   * runs as root from /etc/cron.d/sur-agent (it must read the Docker socket); it never writes anything but a lock file;
#   * the beat token is a header file (mode 0400, root): "Authorization: Bearer <token>", passed with curl -H @file so the token
#     never shows in the process list;
#   * the body is far below the observer's 4096-byte limit (about 50 bytes per container);
#   * AGENT_DRYRUN=1 prints the body instead of sending it (for tests and for a first look).
#
# Version 2 (2026-12-08):
#   * "sur-agent.sh token" makes the beat token ON THIS SERVER (32 random bytes, written to the header file, mode 0400) and prints
#     only its SHA-256. The hash is what the validator registers (in the validator app, one free signature); the Foundation never
#     sees the token. "token --rotate" makes a new one (the old hash stops working once the new one is registered).
#   * AGENT_MODE=validator reports the least that is useful to the owner of a validator: only the containers named in
#     AGENT_CONTAINERS (default "sur-validator sur-surwatch-agent"), the node's head and its NUMBER of peers (no peer addresses), no
#     database section, and the report is named "validator" instead of the host name. The default mode is "full" (the behaviour of
#     version 1, for the Foundation's own servers).
#
# Settings (all optional) come from /opt/sur/agent/agent.env:
#   AGENT_URL, AGENT_HEADER_FILE, AGENT_MOUNTS (default "/ /data"), AGENT_NAME (default: the host name; "validator" in validator mode),
#   AGENT_NODE (Besu container for the chain section, default sur-node), AGENT_PG (PostgreSQL containers to ask with pg_isready; full mode),
#   AGENT_MODE (full | validator, default full), AGENT_CONTAINERS (validator mode: the container names to report)
set -u
AGENT_VERSION=2
ENV_FILE="${AGENT_ENV_FILE:-/opt/sur/agent/agent.env}"
# shellcheck disable=SC1090
[ -r "$ENV_FILE" ] && . "$ENV_FILE"
URL="${AGENT_URL:-https://observer.surnet.ir/ingest/v1/beat}"
HEADER_FILE="${AGENT_HEADER_FILE:-/opt/sur/agent/observer-beat.header}"
MOUNTS="${AGENT_MOUNTS:-/ /data}"
MODE="${AGENT_MODE:-full}"
# the two state files; overridable only so that tests can run as an ordinary user
LOCK_FILE="${AGENT_LOCK_FILE:-/run/sur-agent.lock}"
CPU_FILE="${AGENT_CPU_FILE:-/run/sur-agent.cpu}"
case "$MODE" in
  full) NAME="${AGENT_NAME:-$(hostname)}" ;;
  validator) NAME="${AGENT_NAME:-validator}" ;;
  *) echo "sur-agent: AGENT_MODE must be full or validator, not '$MODE'" >&2; exit 2 ;;
esac
CONTAINERS="${AGENT_CONTAINERS:-sur-validator sur-surwatch-agent}"

# ---- "token": make (or show the hash of) this server's beat token; sends nothing ----
if [ "${1:-}" = "token" ]; then
  rotate=""
  case "${2:-}" in "") ;; --rotate) rotate=1 ;; *) echo "usage: sur-agent.sh token [--rotate]" >&2; exit 2 ;; esac
  if [ "$(id -u)" != 0 ] && [ -z "${AGENT_ALLOW_NONROOT:-}" ]; then echo "sur-agent: run 'token' as root (sudo): the token file is readable by root only" >&2; exit 1; fi
  command -v sha256sum >/dev/null || { echo "sur-agent: sha256sum is missing" >&2; exit 1; }
  tok=""
  if [ -r "$HEADER_FILE" ] && [ -z "$rotate" ]; then
    tok=$(sed -n 's/^Authorization: Bearer //p' "$HEADER_FILE" | head -n 1 | tr -d '[:space:]')
    [ -n "$tok" ] || { echo "sur-agent: $HEADER_FILE exists but holds no token; run 'token --rotate' to replace it" >&2; exit 1; }
    echo "sur-agent: the token already exists; its hash is below (use 'token --rotate' to make a new token)" >&2
  else
    tok=$(head -c 32 /dev/urandom | od -An -tx1 | tr -d '[:space:]')
    [ "${#tok}" = 64 ] || { echo "sur-agent: could not read random bytes" >&2; exit 1; }
    mkdir -p "$(dirname "$HEADER_FILE")" || exit 1
    tmp="$HEADER_FILE.new.$$"
    ( umask 277; echo "Authorization: Bearer $tok" >"$tmp" ) ||{ rm -f "$tmp"; exit 1; }
    mv -f "$tmp" "$HEADER_FILE" || { rm -f "$tmp"; exit 1; }
    echo "sur-agent: a new token was written to $HEADER_FILE (mode 0400, never shown). Register the hash below in the validator app;" >&2
    echo "sur-agent: until it is registered the observer answers 401 to this server's reports." >&2
  fi
  printf '%s' "$tok" | sha256sum | cut -d' ' -f1
  exit 0
fi
[ -z "${1:-}" ] || { echo "usage: sur-agent.sh [token [--rotate]]" >&2; exit 2; }

say() { logger -t sur-agent -- "$*" 2>/dev/null || echo "sur-agent: $*" >&2; }

# one run at a time (a slow Docker daemon must not pile up runs)
if [ -z "${AGENT_DRYRUN:-}" ]; then
  exec 9>"$LOCK_FILE"
  flock -n 9 || exit 0
fi

now=$(date +%s)

# disk: use percent per mount point (a missing mount point is simply absent: the observer says so)
disks=$(for m in $MOUNTS; do
  df -P "$m" 2>/dev/null | awk -v m="$m" 'NR==2 { gsub("%", "", $5); printf "{\"m\":\"%s\",\"p\":%d}\n", m, $5 }'
done | jq -s -c '.')
[ -n "$disks" ] || disks='[]'

# memory: percent of RAM that is NOT available (MemAvailable counts reclaimable cache as free)
mem_used_pct=$(awk '/^MemTotal:/ {t=$2} /^MemAvailable:/ {a=$2} END { if (t > 0) printf "%.0f", (t - a) * 100 / t; else print 0 }' /proc/meminfo)

# cpu: percent of CPU time that was NOT idle (iowait counts as idle), averaged since the previous run (about one minute; the
# counters of the previous run sit in /run/sur-agent.cpu). With no usable previous sample (first run, reboot, a gap longer than
# five minutes) it measures over one second instead. A dry run never touches the state file.
cpu_sample() { awk '/^cpu / { t = 0; for (i = 2; i <= 9; i++) t += $i; printf "%d %d", t, $5 + $6 }' /proc/stat; }
read -r cpu_t1 cpu_i1 <<<"$(cpu_sample)"
cpu_used_pct=null
cpu_prev=""
[ -r "$CPU_FILE" ] && cpu_prev=$(cat "$CPU_FILE" 2>/dev/null)
read -r cpu_t0 cpu_i0 cpu_at0 <<<"$cpu_prev"
if [ -z "${cpu_at0:-}" ] || [ "$((now - cpu_at0))" -lt 20 ] || [ "$((now - cpu_at0))" -gt 300 ] || [ "$cpu_t1" -le "$cpu_t0" ] 2>/dev/null; then
  cpu_t0=$cpu_t1; cpu_i0=$cpu_i1
  sleep 1
  read -r cpu_t1 cpu_i1 <<<"$(cpu_sample)"
fi
if [ "$((cpu_t1 - cpu_t0))" -gt 0 ] 2>/dev/null; then
  cpu_used_pct=$(awk -v dt="$((cpu_t1 - cpu_t0))" -v di="$((cpu_i1 - cpu_i0))" 'BEGIN { p = (dt - di) * 100 / dt; if (p < 0) p = 0; if (p > 100) p = 100; printf "%.0f", p }')
fi
[ -n "${AGENT_DRYRUN:-}" ] || printf '%s %s %s\n' "$cpu_t1" "$cpu_i1" "$now" >"$CPU_FILE" 2>/dev/null || true

load1=$(cut -d' ' -f1 /proc/loadavg)
cores=$(nproc)
uptime_s=$(cut -d. -f1 /proc/uptime)

# containers: name, docker state, health (empty when the image has no health check)
if ! containers=$(docker ps -a --format '{{.Names}}|{{.State}}|{{.Status}}' 2>/dev/null | jq -R -s -c '
    split("\n") | map(select(length > 0) | split("|") | {
      n: .[0], s: .[1],
      h: (if (.[2] | test("\\(unhealthy\\)")) then "unhealthy"
          elif (.[2] | test("\\(healthy\\)")) then "healthy"
          elif (.[2] | test("starting")) then "starting" else "" end)
    } | with_entries(select(.value != "")))'); then
  containers='[]'
fi
[ -n "$containers" ] || containers='[]'
if [ "$MODE" = validator ]; then
  # only the containers the validator named (AGENT_CONTAINERS); the others on the server are none of the observer's business
  names=$(jq -n -c --arg list "$CONTAINERS" '$list | split(" ") | map(select(length > 0))') || names='[]'
  containers=$(printf '%s' "$containers" | jq -c --argjson names "$names" 'map(select(.n as $x | $names | index($x)))') || containers='[]'
fi

# chain: what the internal Besu node itself says (its head and its peers with their latest blocks). Its RPC listens inside the Docker
# network only and wants a "localhost" Host header. This is how the observer sees the boot node and node 2 without an agent
# on those servers. null when the node does not answer.
NODE="${AGENT_NODE:-sur-node}"
chain='null'
node_ip=$(docker inspect "$NODE" --format '{{range .NetworkSettings.Networks}}{{.IPAddress}} {{end}}' 2>/dev/null | awk '{print $1}')
if [ -n "$node_ip" ]; then
  rpc() { curl -s -m 5 -H 'Host: localhost' -H 'Content-Type: application/json' -d "{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"$1\",\"params\":[]}" "http://$node_ip:${AGENT_NODE_PORT:-8545}"; }
  head_hex=$(rpc eth_blockNumber | jq -r '.result // empty' 2>/dev/null)
  peers=$(rpc admin_peers | jq -c '[.result[]? | {ip: (.network.remoteAddress | split(":")[0]), lb: .protocols.eth.latestBlock}]' 2>/dev/null)
  if [ -n "$head_hex" ] && [ -n "$peers" ]; then
    if [ "$MODE" = validator ]; then
      # the number of peers only, never their addresses
      chain=$(jq -n -c --argjson head "$((head_hex))" --argjson peers "$peers" '{head: $head, peer_count: ($peers | length)}' 2>/dev/null) || chain='null'
    else
      chain=$(jq -n -c --argjson head "$((head_hex))" --argjson peers "$peers" '{head: $head, peers: $peers}' 2>/dev/null) || chain='null'
    fi
  fi
fi

# databases: pg_isready inside each named PostgreSQL container (AGENT_PG="name1 name2"); a container can be "running" while its
# database accepts no connection, which only this shows
dbs='[]'
if [ -n "${AGENT_PG:-}" ] && [ "$MODE" = full ]; then
  dbs=$(for n in $AGENT_PG; do
    if timeout 8 docker exec "$n" pg_isready -q >/dev/null 2>&1; then ok=true; else ok=false; fi
    printf '{"n":"%s","ok":%s}\n' "$n" "$ok"
  done | jq -s -c '.')
  [ -n "$dbs" ] || dbs='[]'
fi

body=$(jq -n -c --arg service "$NAME" --argjson at "$now" --argjson disks "$disks" --argjson mem "$mem_used_pct" --argjson cpu "$cpu_used_pct" \
  --argjson load1 "$load1" --argjson cores "$cores" --argjson up "$uptime_s" --argjson containers "$containers" --argjson chain "$chain" --argjson dbs "$dbs" \
  '{v: 2, service: $service, status: "ok", ok: true, at: $at, disks: $disks, mem_used_pct: $mem, cpu_used_pct: $cpu, load1: $load1, cores: $cores, uptime_s: $up, containers: $containers, chain: $chain, dbs: $dbs}') || { say "could not build the report"; exit 1; }

if [ -n "${AGENT_DRYRUN:-}" ]; then
  printf '%s\n' "$body"
  exit 0
fi
if [ "${#body}" -gt 3900 ]; then
  say "report is ${#body} bytes, near the observer's 4096 limit"
fi
if ! out=$(curl -sS -m 15 -o /dev/null -w '%{http_code}' -X POST -H 'Content-Type: application/json' -H "@$HEADER_FILE" --data-binary "$body" "$URL" 2>&1); then
  say "send failed: $out"
  exit 1
fi
[ "$out" = "204" ] || { say "the observer answered HTTP $out"; exit 1; }
