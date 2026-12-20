#!/usr/bin/env bats
# The join watcher must capture the EOS connection-type line, which carries the
# authoritative direct-vs-relay proof (NetworkType=[EOS_NCT_DirectConnection]).
# Before, PAT dropped it, so a direct connection could never be proven from the log.

pat() { sed -n "s/^PAT='\(.*\)'\$/\1/p" "$BATS_TEST_DIRNAME/../scripts/join-watch.sh"; }

@test "PAT captures a direct-connection establishment line" {
  line='[2026.11.04-02.12.18:900][98]LogEOSSDK: LogEOSP2P: Connection established. ConnectionType=[EOS_CET_NewConnection] NetworkType=[EOS_NCT_DirectConnection]'
  run grep -qE "$(pat)" <<<"$line"
  [ "$status" -eq 0 ]
}

@test "PAT captures a relayed-connection establishment line" {
  line='[2026.11.03-17.59.55:900][854]LogEOSSDK: LogEOSP2P: Connection established. NetworkType=[EOS_NCT_RelayedConnection]'
  run grep -qE "$(pat)" <<<"$line"
  [ "$status" -eq 0 ]
}

@test "PAT ignores ordinary gameplay noise" {
  line='[2026.11.04-02.12.24:571][683]LogUWEAnalytics: Warning: RecordPlayerEvent item_equipped'
  run grep -qE "$(pat)" <<<"$line"
  [ "$status" -ne 0 ]
}

# The watcher's heartbeat with its helpers stubbed and its 30 s sleep cut short, run until the stub
# friend-accept.py has been called $1 times. The stub prints the lines of $DATA_DIR/fa.lines, one per call.
run_watcher_until_friend_calls() {
  local b="$BATS_TEST_TMPDIR/bin" t="$BATS_TEST_TMPDIR/tools" watcher children
  export DATA_DIR="$BATS_TEST_TMPDIR/data" SN2_CONTROL_DIR="$BATS_TEST_TMPDIR/data/control" HOST_NAME='SN2 Host'
  export UE_LOG="$DATA_DIR/game.log" JOIN_WATCH_LOG="$DATA_DIR/game.log" PATH="$t:$PATH"
  mkdir -p "$b" "$t" "$SN2_CONTROL_DIR" "$DATA_DIR/run" "$DATA_DIR/logs"; : >"$UE_LOG"
  cp "$BATS_TEST_DIRNAME/../scripts/join-watch.sh" "$BATS_TEST_DIRNAME/../scripts/common.sh" "$b/"
  for helper in join-page.py discord-notify.py map-chart.py; do printf 'import sys\nsys.exit(0)\n' >"$b/$helper"; done
  for helper in save-stage.sh steam-config.sh; do printf '#!/bin/sh\nexit 0\n' >"$b/$helper"; chmod +x "$b/$helper"; done
  cat >"$b/friend-accept.py" <<'PY'
import os, sys
d = os.environ["DATA_DIR"]
counter = os.path.join(d, "fa.n")
n = int(open(counter).read()) + 1 if os.path.exists(counter) else 1
lines = open(os.path.join(d, "fa.lines")).read().splitlines()
line = lines[n - 1] if n <= len(lines) else ('{"count": 0, "names": []}' if "--pending" in sys.argv else "")
print(line, flush=True)
open(counter, "w").write(str(n))
sys.exit(1 if line.startswith("friend accept ") else 0)
PY
  printf '#!/bin/sh\n/bin/sleep .05\n' >"$t/sleep"
  printf '#!/bin/sh\nexit 0\n' >"$t/x11vnc"
  cat >"$t/grep" <<'SH'
#!/bin/sh
if [ "${1:-}" = -a ] && [ "${2:-}" = --line-buffered ]; then shift 2; set -- -a "$@"; fi
exec /bin/grep "$@"
SH
  chmod +x "$t/"*
  "$b/join-watch.sh" & watcher=$!
  for _ in $(seq 1 200); do [ "$(cat "$DATA_DIR/fa.n" 2>/dev/null || echo 0)" -ge "$1" ] && break; /bin/sleep .05; done
  /bin/sleep .3
  children=$(pgrep -P "$watcher" 2>/dev/null || true)
  while IFS= read -r child; do [ -z "$child" ] || kill "$child" 2>/dev/null || true; done <<<"$children"
  kill "$watcher" 2>/dev/null || true
  wait "$watcher" || true
}

@test "friend accept: an expected skip stays out of the log; a failure is logged once until it changes" {
  mkdir -p "$BATS_TEST_TMPDIR/data"
  printf '%s\n' 'friend accept skipped: NotReady: no web session yet' 'friend accept failed: HTTPError: HTTP Error 500' \
    'friend accept failed: HTTPError: HTTP Error 500' 'friend accepted: Diver (76561198000000002)' >"$BATS_TEST_TMPDIR/data/fa.lines"
  AUTO_ACCEPT_FRIENDS=1 run_watcher_until_friend_calls 4
  log="$BATS_TEST_TMPDIR/data/logs/join_watch.log"; cat "$log"
  [ "$(grep -c 'friend accept skipped' "$log")" -eq 0 ]
  [ "$(grep -c 'friend accept failed: HTTPError' "$log")" -eq 1 ]
  grep -q 'friend accepted: Diver' "$log"
}

@test "friend accept: a failed read-only count reaches the log" {
  mkdir -p "$BATS_TEST_TMPDIR/data"
  printf '%s\n' 'friend accept failed: ValueError: friends list refused: success=2' >"$BATS_TEST_TMPDIR/data/fa.lines"
  AUTO_ACCEPT_FRIENDS=0 run_watcher_until_friend_calls 1
  log="$BATS_TEST_TMPDIR/data/logs/join_watch.log"; cat "$log"
  grep -q 'friend accept failed: ValueError: friends list refused' "$log"
}

# The watcher with its helpers stubbed, a stub moonpool that records its arguments, and lines written
# to the game log once it is running. $1: players in status.json (a JSON array of names).
run_watcher_with_log_lines() {
  local b="$BATS_TEST_TMPDIR/bin" t="$BATS_TEST_TMPDIR/tools" watcher children players=$1; shift
  export DATA_DIR="$BATS_TEST_TMPDIR/data" SN2_CONTROL_DIR="$BATS_TEST_TMPDIR/data/control" HOST_NAME='SN2 Host'
  export UE_LOG="$DATA_DIR/game.log" JOIN_WATCH_LOG="$DATA_DIR/game.log" PATH="$t:$PATH"
  mkdir -p "$b" "$t" "$SN2_CONTROL_DIR" "$DATA_DIR/run" "$DATA_DIR/logs"; : >"$UE_LOG"
  jq -n --argjson p "$players" '{players: ([{name: "SN2 Host"}] + ($p | map({name: .})))}' >"$SN2_CONTROL_DIR/status.json"
  cp "$BATS_TEST_DIRNAME/../scripts/join-watch.sh" "$BATS_TEST_DIRNAME/../scripts/common.sh" "$b/"
  for helper in join-page.py discord-notify.py map-chart.py friend-accept.py; do printf 'import sys\nsys.exit(0)\n' >"$b/$helper"; done
  for helper in save-stage.sh steam-config.sh; do printf '#!/bin/sh\nexit 0\n' >"$b/$helper"; chmod +x "$b/$helper"; done
  # shellcheck disable=SC2016 # expanded by the stub when the watcher calls it
  printf '#!/bin/sh\necho "$*" >>"$DATA_DIR/moonpool.calls"\n' >"$t/moonpool"
  printf '#!/bin/sh\n/bin/sleep .05\n' >"$t/sleep"
  printf '#!/bin/sh\nexit 0\n' >"$t/x11vnc"
  cat >"$t/grep" <<'SH'
#!/bin/sh
if [ "${1:-}" = -a ] && [ "${2:-}" = --line-buffered ]; then shift 2; set -- -a "$@"; fi
exec /bin/grep "$@"
SH
  chmod +x "$t/"*
  "$b/join-watch.sh" & watcher=$!
  /bin/sleep .5
  for line in "$@"; do printf '%s\n' "$line" >>"$UE_LOG"; /bin/sleep 1.5; done
  /bin/sleep 1
  children=$(pgrep -P "$watcher" 2>/dev/null || true)
  while IFS= read -r child; do [ -z "$child" ] || kill "$child" 2>/dev/null || true; done <<<"$children"
  kill "$watcher" 2>/dev/null || true
  wait "$watcher" || true
}

FAILED='LogOnlineSession: Warning: EOS: [FOnlineSessionEOS::ReassertLobbyOwnership] Session GameSession: PromoteMember failed with EOS_EResult EOS_TimedOut.'

@test "lobby ownership lost with nobody on: the game re-hosts" {
  run_watcher_with_log_lines '[]' "$FAILED"
  cat "$DATA_DIR/logs/join_watch.log"
  [ "$(cat "$DATA_DIR/moonpool.calls")" = "server host --now" ]
  grep -q 'nobody is on: re-hosting' "$DATA_DIR/logs/join_watch.log"
}

@test "lobby ownership lost again on the fresh start: three re-hosts in the window, then a new window" {
  # lobby_lost as shipped, called straight: the harness above does not reliably deliver later lines.
  export OUT="$BATS_TEST_TMPDIR/out" CALLS="$BATS_TEST_TMPDIR/calls"; : >"$CALLS"
  stamp() { echo now; }
  names() { :; }
  moonpool() { echo "$*" >>"$CALLS"; }
  date() { echo "$clock"; }
  eval "$(sed -n '/^REHOST_GAP_S=/,/^}/p' "$BATS_TEST_DIRNAME/../scripts/join-watch.sh")"
  clock=1700000000
  for _ in 1 2 3 4; do lobby_lost; clock=$((clock + 80)); done
  wait
  [ "$(grep -c '^server host --now$' "$CALLS")" -eq 3 ]
  [ "$(grep -c 'still failing after 3 re-hosts' "$OUT")" -eq 1 ]
  clock=1700000900
  lobby_lost; wait
  [ "$(grep -c '^server host --now$' "$CALLS")" -eq 4 ]
}

@test "lobby ownership lost with players on: logged, no re-host" {
  run_watcher_with_log_lines '["Diver"]' "$FAILED"
  [ ! -e "$DATA_DIR/moonpool.calls" ]
  grep -q 'with players on: not re-hosting' "$DATA_DIR/logs/join_watch.log"
}

# The watcher sees the game up, then gone. $1 runs just before the game goes. Records every Discord call.
run_watcher_through_a_stop() {
  local b="$BATS_TEST_TMPDIR/bin" t="$BATS_TEST_TMPDIR/tools" watcher children
  export DATA_DIR="$BATS_TEST_TMPDIR/data" SN2_CONTROL_DIR="$BATS_TEST_TMPDIR/data/control" HOST_NAME='SN2 Host'
  export UE_LOG="$DATA_DIR/game.log" JOIN_WATCH_LOG="$DATA_DIR/game.log" PATH="$t:$PATH"
  mkdir -p "$b" "$t" "$SN2_CONTROL_DIR" "$DATA_DIR/run" "$DATA_DIR/logs"; : >"$UE_LOG"
  cp "$BATS_TEST_DIRNAME/../scripts/join-watch.sh" "$b/"
  # common.sh as shipped, with the game's pid read from a file this test controls.
  # shellcheck disable=SC2016 # expanded when the watcher calls it
  { cat "$BATS_TEST_DIRNAME/../scripts/common.sh"; printf '\ngame_pid() { cat "$DATA_DIR/fake.pid" 2>/dev/null; }\n'; } >"$b/common.sh"
  for helper in join-page.py map-chart.py friend-accept.py; do printf 'import sys\nsys.exit(0)\n' >"$b/$helper"; done
  printf 'import os, sys\nopen(os.environ["DATA_DIR"] + "/notify.calls", "a").write(" ".join(sys.argv[1:]) + "\\n")\n' >"$b/discord-notify.py"
  for helper in save-stage.sh steam-config.sh; do printf '#!/bin/sh\nexit 0\n' >"$b/$helper"; chmod +x "$b/$helper"; done
  printf '#!/bin/sh\n/bin/sleep .05\n' >"$t/sleep"
  printf '#!/bin/sh\nexit 0\n' >"$t/x11vnc"
  cat >"$t/grep" <<'SH'
#!/bin/sh
if [ "${1:-}" = -a ] && [ "${2:-}" = --line-buffered ]; then shift 2; set -- -a "$@"; fi
exec /bin/grep "$@"
SH
  chmod +x "$t/"*
  echo 999999 >"$DATA_DIR/fake.pid"
  "$b/join-watch.sh" & watcher=$!
  /bin/sleep 2
  "$1"
  rm -f "$DATA_DIR/fake.pid"
  /bin/sleep 2
  children=$(pgrep -P "$watcher" 2>/dev/null || true)
  while IFS= read -r child; do [ -z "$child" ] || kill "$child" 2>/dev/null || true; done <<<"$children"
  kill "$watcher" 2>/dev/null || true
  wait "$watcher" || true
  cat "$DATA_DIR/notify.calls"
}
restart_by_moonpool() { SN2_IN_CONTAINER=1 SN2_RUN_DIR="$DATA_DIR/run" SN2_RESTART_WAIT=0 "$BATS_TEST_DIRNAME/../bin/moonpool" server host --now; }
old_planned_stop() { touch -d "@$(($(date +%s) - 600))" "$DATA_DIR/run/planned-stop"; }

@test "a restart by moonpool posts no outage, though its stop flag is gone before the watcher looks" {
  run_watcher_through_a_stop restart_by_moonpool
  [ ! -e "$DATA_DIR/run/stopped" ]
  [ "$(cat "$DATA_DIR/discord/override")" = restarting ]
  run ! grep -q '^event outage' "$DATA_DIR/notify.calls"
}

@test "a game that dies by itself posts an outage, also when the last planned stop is old" {
  run_watcher_through_a_stop true
  [ "$(grep -c '^event outage' "$DATA_DIR/notify.calls")" -eq 1 ]
  rm -rf "$DATA_DIR"
  run_watcher_through_a_stop old_planned_stop
  [ "$(grep -c '^event outage' "$DATA_DIR/notify.calls")" -eq 1 ]
}

# mod_never_started with ps stubbed to report how long the game has run ($1 seconds).
mod_check() {
  local t="$BATS_TEST_TMPDIR/tools"
  mkdir -p "$t" "$BATS_TEST_TMPDIR/control"
  printf '#!/bin/sh\necho "  %s"\n' "$1" >"$t/ps"; chmod +x "$t/ps"
  PATH="$t:$PATH" CONTROL_DIR="$BATS_TEST_TMPDIR/control" bash -c \
    '. "$1/scripts/common.sh"; CONTROL_DIR=$2; mod_never_started 4242' bash "$BATS_TEST_DIRNAME/.." "$BATS_TEST_TMPDIR/control"
}

@test "host mod check: no readiness report 10 minutes after launch counts as never started" {
  run mod_check 700
  [ "$status" -eq 0 ]
}

@test "host mod check: a report written after the launch, or a young game, does not" {
  mkdir -p "$BATS_TEST_TMPDIR/control"
  touch "$BATS_TEST_TMPDIR/control/readiness.json"
  run mod_check 700
  [ "$status" -ne 0 ]
  rm "$BATS_TEST_TMPDIR/control/readiness.json"
  run mod_check 120
  [ "$status" -ne 0 ]
}

@test "host mod check: a report from before this launch does not count" {
  mkdir -p "$BATS_TEST_TMPDIR/control"
  touch -d '@1' "$BATS_TEST_TMPDIR/control/readiness.json"
  run mod_check 700
  [ "$status" -eq 0 ]
}
