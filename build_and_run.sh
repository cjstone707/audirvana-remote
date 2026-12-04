#!/bin/bash
set -e
cd "$(dirname "$0")"

swift build

APP="AudirvanaRemote.app"
mkdir -p "$APP/Contents/MacOS"
cp .build/debug/AudirvanaRemote "$APP/Contents/MacOS/AudirvanaRemote"

# Copying a new binary over the bundle invalidates its signature, and launchd then refuses to
# spawn it ("Launchd job spawn failed", error 162). Re-sign ad hoc.
codesign --force --deep -s - "$APP"

pkill -x AudirvanaRemote 2>/dev/null || true
sleep 0.5

open "$APP"
echo "Launched $APP"
