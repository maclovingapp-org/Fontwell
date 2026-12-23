#!/bin/bash
# Build Fontwell and launch the freshly built .app bundle.
#
#   ./script/build_and_run.sh              Debug build, stop any running Fontwell, launch it.
#   ./script/build_and_run.sh --debug      Launch under LLDB (attached to the running app).
#   ./script/build_and_run.sh --logs       Launch, then stream Fontwell's unified logs.
#   ./script/build_and_run.sh --telemetry  Launch, then stream signpost/performance events.
#   ./script/build_and_run.sh --verify     Launch and run automated smoke checks, then exit
#                                          non-zero if any check fails. Leaves the app running.
#   ./script/build_and_run.sh --release    Build the Release configuration instead of Debug.
#
# Output lives in ./build/DerivedData so you never have to look for DerivedData paths.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

CONFIGURATION="Debug"
MODE="run"
for arg in "$@"; do
  case "$arg" in
    --debug) MODE="debug" ;;
    --logs) MODE="logs" ;;
    --telemetry) MODE="telemetry" ;;
    --verify) MODE="verify" ;;
    --release) CONFIGURATION="Release" ;;
    -h|--help) sed -n '2,12p' "$0"; exit 0 ;;
    *) echo "Unknown option: $arg" >&2; exit 2 ;;
  esac
done
if [[ "$MODE" == "verify" && "$CONFIGURATION" == "Release" ]]; then
  echo "--verify uses DEBUG-only automation hooks; use it without --release." >&2
  exit 2
fi

DERIVED="$ROOT/build/DerivedData"
APP="$DERIVED/Build/Products/$CONFIGURATION/Fontwell.app"
BUNDLE_ID="app.fontwell.Fontwell"

echo "▸ Stopping any running Fontwell"
if pgrep -x Fontwell >/dev/null 2>&1; then
  osascript -e "tell application id \"$BUNDLE_ID\" to quit" >/dev/null 2>&1 || true
  for _ in $(seq 1 50); do pgrep -x Fontwell >/dev/null 2>&1 || break; sleep 0.1; done
  pkill -x Fontwell >/dev/null 2>&1 || true
fi

echo "▸ Building ($CONFIGURATION)"
mkdir -p "$ROOT/build"
set +e
xcodebuild -project Fontwell.xcodeproj -scheme Fontwell -configuration "$CONFIGURATION" \
  -derivedDataPath "$DERIVED" -destination 'platform=macOS' build > "$ROOT/build/last-build.log" 2>&1
STATUS=$?
set -e
if [[ $STATUS -ne 0 ]]; then
  grep -E "error:" "$ROOT/build/last-build.log" | sort -u | head -40 >&2 || true
  echo "✗ Build failed. Full log: build/last-build.log" >&2
  exit $STATUS
fi
WARNINGS=$( { grep -E "warning:" "$ROOT/build/last-build.log" || true; } | { grep -v appintentsmetadataprocessor || true; } | sort -u | wc -l | tr -d ' ')
echo "✓ Build succeeded ($WARNINGS warnings) → ${APP#$ROOT/}"

echo "▸ Launching Fontwell.app"
open "$APP"

wait_for_process() {
  for _ in $(seq 1 100); do
    PID=$(pgrep -x Fontwell || true)
    [[ -n "$PID" ]] && return 0
    sleep 0.1
  done
  echo "✗ Fontwell did not start" >&2
  exit 1
}

case "$MODE" in
  run)
    wait_for_process
    echo "✓ Fontwell is running (pid $PID)"
    ;;
  debug)
    wait_for_process
    echo "▸ Attaching LLDB to pid $PID (type 'continue' to resume, 'detach' to leave it running)"
    exec lldb -p "$PID"
    ;;
  logs)
    wait_for_process
    echo "▸ Streaming logs (Ctrl-C to stop)"
    exec log stream --style compact --level info --predicate "subsystem == \"$BUNDLE_ID\""
    ;;
  telemetry)
    wait_for_process
    echo "▸ Streaming signposts and performance events (Ctrl-C to stop)"
    exec log stream --style compact --signpost --predicate "subsystem == \"$BUNDLE_ID\" AND (category == \"PointsOfInterest\" OR category == \"catalog\" OR category == \"activation\")"
    ;;
  verify)
    wait_for_process
    TOOLS="$ROOT/build/tools"
    mkdir -p "$TOOLS"
    # A tiny helper that posts DEBUG automation commands and waits for the JSON reply.
    if [[ ! -x "$TOOLS/fontwell-debug" || "$0" -nt "$TOOLS/fontwell-debug" ]]; then
      cat > "$TOOLS/fontwell-debug.swift" <<'SWIFT'
import AppKit
import Foundation
var info: [String: String] = [:]
for argument in CommandLine.arguments.dropFirst() {
    let parts = argument.split(separator: "=", maxSplits: 1).map(String.init)
    if parts.count == 2 { info[parts[0]] = parts[1] }
}
let reply = FileManager.default.temporaryDirectory.appendingPathComponent("fontwell-reply-\(UUID().uuidString).json").path
info["reply"] = reply
DistributedNotificationCenter.default().postNotificationName(Notification.Name("app.fontwell.debug"), object: nil, userInfo: info, deliverImmediately: true)
let deadline = Date().addingTimeInterval(Double(info["timeout"] ?? "20") ?? 20)
while Date() < deadline {
    if let data = FileManager.default.contents(atPath: reply) {
        FileHandle.standardOutput.write(data)
        try? FileManager.default.removeItem(atPath: reply)
        exit(0)
    }
    RunLoop.current.run(until: Date().addingTimeInterval(0.1))
}
FileHandle.standardError.write("timed out waiting for Fontwell\n".data(using: .utf8)!)
exit(1)
SWIFT
      swiftc -O -o "$TOOLS/fontwell-debug" "$TOOLS/fontwell-debug.swift" >/dev/null
    fi
    DBG="$TOOLS/fontwell-debug"
    FAIL=0
    check() { if eval "$2"; then echo "  ✓ $1"; else echo "  ✗ $1"; FAIL=1; fi; }
    json() { python3 -c "import json,sys; d=json.load(sys.stdin); print($1)"; }

    echo "▸ Verifying"
    sleep 2
    STATE=""
    for _ in $(seq 1 60); do
      STATE=$("$DBG" cmd=state wait=200 2>/dev/null || true)
      FACES=$(echo "$STATE" | json "d.get('faces',0)" 2>/dev/null || echo 0)
      INDEXING=$(echo "$STATE" | json "d.get('indexing')" 2>/dev/null || echo True)
      [[ "$FACES" -gt 0 && "$INDEXING" == "False" ]] && break
      sleep 1
    done
    check "Fontwell responds to automation" "[[ -n \"\$STATE\" ]]"
    check "Real fonts discovered ($FACES styles)" "[[ \"\$FACES\" -gt 50 ]]"
    WINDOWS=$("$DBG" cmd=windows 2>/dev/null || echo '{}')
    check "Main window is visible" "echo '$WINDOWS' | grep -q '\"title\"'"
    FRONT=$(lsappinfo info -only bundleID "$(lsappinfo front)" 2>/dev/null || true)
    check "Fontwell runs as a regular foreground app" "lsappinfo info -only ApplicationType -app $BUNDLE_ID 2>/dev/null | grep -q Foreground"
    OUT=$("$DBG" cmd=select arg=all 2>/dev/null)
    FAMILIES=$(echo "$OUT" | json "d['families']")
    check "Browser shows font families ($FAMILIES)" "[[ \"\$FAMILIES\" -gt 10 ]]"
    OUT=$("$DBG" cmd=search arg=Helvetica wait=800 2>/dev/null)
    check "Search finds Helvetica" "echo '$OUT' | json \"'Helvetica' in d['firstFamilies']\" | grep -q True"
    "$DBG" cmd=search arg= >/dev/null
    OUT=$("$DBG" cmd=selectFamily arg=Georgia wait=600 2>/dev/null)
    check "Selecting a family works" "echo '$OUT' | json \"d['inspected']\" | grep -q Georgia"
    OUT=$("$DBG" cmd=view arg=list wait=600 2>/dev/null); "$DBG" cmd=view arg=grid >/dev/null
    check "Grid/List switching works" "[[ -n \"\$OUT\" ]]"
    OUT=$("$DBG" cmd=select arg=system 2>/dev/null)
    check "System Fonts source lists fonts" "[[ \$(echo '$OUT' | json \"d['families']\") -gt 10 ]]"
    "$DBG" cmd=select arg=all >/dev/null
    if [[ $FAIL -eq 0 ]]; then
      echo "✓ Verification passed. Fontwell is running."
    else
      echo "✗ Verification failed" >&2
      exit 1
    fi
    ;;
esac
